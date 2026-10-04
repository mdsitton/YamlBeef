// Zig YAML benchmark: zig-yamlbench <tree|typed|suite> <input> <min-samples>, with zig-yaml 0.2.0
// (kubkon/zig-yaml, "a basic YAML parser", built from deps/zig-yaml as the `yaml` module).
//   tree   Yaml.load: every document of every stream into zig-yaml's Value tree (scalars as their
//          text, true/false as booleans, empty values as .empty; mapping keys as the raw text of the
//          key token), then Yaml.deinit
//   typed  n/a (exit 3): zig-yaml's typed parse maps YAML mappings only onto structs, so the model's
//          string-keyed maps (labels, annotations, matchLabels, nodeSelector) cannot be expressed
//   suite  the yaml-test-suite protocol (../suite.py): accept/reject only (no event API)
// A .batch input is split at NUL bytes before timing, each part loaded as its own stream. The check
// line is check-text (../reference.py), computed from the Value tree: an .empty value or a scalar whose
// text is a YAML null counts as null (the tree does not keep the scalar's style), a boolean as the
// text true/false. Allocations use the general-purpose allocator std.process.Init provides.
const std = @import("std");
const Yaml = @import("yaml").Yaml;

const Measurement = struct { median_ns: f64, samples: usize, converged: bool };

/// The shared rule (see ../run.sh): warm up for at least 1 s, then time single runs until at least
/// `min_samples` were taken and at least 60% lie within ±10% of their median, or 10 s / 1000 samples.
/// (JsonBeef's bench/compare/zig/common.zig.)
fn measure(io: std.Io, gpa: std.mem.Allocator, min_samples: usize, context: anytype, comptime op: fn (@TypeOf(context)) void) !Measurement {
    const warm = std.Io.Timestamp.now(io, .awake);
    while (true) {
        op(context);
        if (warm.untilNow(io, .awake).nanoseconds >= std.time.ns_per_s) break;
    }
    var samples: std.ArrayList(f64) = .empty;
    defer samples.deinit(gpa);
    var sorted: std.ArrayList(f64) = .empty;
    defer sorted.deinit(gpa);
    const start = std.Io.Timestamp.now(io, .awake);
    while (true) {
        const t0 = std.Io.Timestamp.now(io, .awake);
        op(context);
        try samples.append(gpa, @floatFromInt(t0.untilNow(io, .awake).nanoseconds));
        sorted.clearRetainingCapacity();
        try sorted.appendSlice(gpa, samples.items);
        std.mem.sort(f64, sorted.items, {}, std.sort.asc(f64));
        const n = sorted.items.len;
        const median = if (n % 2 == 1) sorted.items[n / 2] else (sorted.items[n / 2 - 1] + sorted.items[n / 2]) / 2;
        if (n >= min_samples) {
            var within: usize = 0;
            for (samples.items) |s| {
                if (s >= median * 0.9 and s <= median * 1.1) within += 1;
            }
            if (@as(f64, @floatFromInt(within)) >= 0.6 * @as(f64, @floatFromInt(n)))
                return .{ .median_ns = median, .samples = n, .converged = true };
        }
        if (n >= 1000 or start.untilNow(io, .awake).nanoseconds >= 10 * std.time.ns_per_s)
            return .{ .median_ns = median, .samples = n, .converged = false };
    }
}

/// Prints to stdout unbuffered (the check line must be out before a crash)
fn out(io: std.Io, comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, fmt, args) catch return;
    std.Io.File.stdout().writeStreamingAll(io, line) catch {};
}

fn codePoints(s: []const u8) u64 {
    var n: u64 = 0;
    for (s) |b| n += @intFromBool(b & 0xC0 != 0x80);
    return n;
}

fn isNullText(s: []const u8) bool {
    const nulls = [_][]const u8{ "", "~", "null", "Null", "NULL" };
    for (nulls) |n| {
        if (std.mem.eql(u8, s, n)) return true;
    }
    return false;
}

const TextCheck = struct {
    docs: u64 = 0,
    maps: u64 = 0,
    seqs: u64 = 0,
    scalars: u64 = 0,
    nulls: u64 = 0,
    chars: u64 = 0,

    fn scalar(c: *TextCheck, s: []const u8) void {
        c.scalars += 1;
        if (isNullText(s)) c.nulls += 1 else c.chars += codePoints(s);
    }

    fn walk(c: *TextCheck, v: Yaml.Value) void {
        switch (v) {
            .empty => {
                c.scalars += 1;
                c.nulls += 1;
            },
            .scalar => |s| c.scalar(s),
            .boolean => |b| c.scalar(if (b) "true" else "false"),
            .list => |list| {
                c.seqs += 1;
                for (list) |item| c.walk(item);
            },
            .map => |map| {
                c.maps += 1;
                for (map.keys(), map.values()) |k, x| {
                    c.scalar(k);
                    c.walk(x);
                }
            },
        }
    }
};

const Ctx = struct {
    gpa: std.mem.Allocator,
    streams: []const []const u8,
};

fn opTree(ctx: *const Ctx) void {
    for (ctx.streams) |s| {
        var y: Yaml = .{ .source = s };
        y.load(ctx.gpa) catch std.process.exit(1);
        y.deinit(ctx.gpa);
    }
}

fn suite(io: std.Io, gpa: std.mem.Allocator, listfile: []const u8) !void {
    const list = try std.Io.Dir.cwd().readFileAlloc(io, listfile, gpa, .unlimited);
    var it = std.mem.splitScalar(u8, list, '\n');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        out(io, "=== {s}\n", .{dir});
        const path = try std.fmt.allocPrint(gpa, "{s}/in.yaml", .{dir});
        defer gpa.free(path);
        const data = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited);
        defer gpa.free(data);
        var y: Yaml = .{ .source = data };
        const ok = if (y.load(gpa)) |_| true else |_| false;
        y.deinit(gpa);
        out(io, "+++ {s}\n", .{if (ok) "ok" else "error"});
    }
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const io = init.io;
    const gpa = init.gpa;
    if (args.len >= 3 and std.mem.eql(u8, args[1], "suite")) {
        try suite(io, gpa, args[2]);
        return;
    }
    if (args.len < 4) {
        std.debug.print("usage: zig-yamlbench <tree|typed|suite> <input> <min-samples>\n", .{});
        std.process.exit(2);
    }
    if (!std.mem.eql(u8, args[1], "tree")) std.process.exit(3);
    const min_samples = try std.fmt.parseInt(usize, args[3], 10);
    const data = try std.Io.Dir.cwd().readFileAlloc(io, args[2], gpa, .unlimited);
    var streams: std.ArrayList([]const u8) = .empty;
    if (std.mem.endsWith(u8, args[2], ".batch")) {
        var parts = std.mem.splitScalar(u8, data, 0);
        while (parts.next()) |p| {
            if (p.len > 0) try streams.append(gpa, try gpa.dupe(u8, p));
        }
    } else try streams.append(gpa, data);

    var c: TextCheck = .{};
    for (streams.items) |s| {
        var y: Yaml = .{ .source = s };
        y.load(gpa) catch |err| {
            std.debug.print("error: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        for (y.docs.items) |doc| {
            c.docs += 1;
            c.walk(doc);
        }
        y.deinit(gpa);
    }
    out(io, "check-text: {d} {d} {d} {d} {d} {d}\n", .{ c.docs, c.maps, c.seqs, c.scalars, c.nulls, c.chars });
    const ctx: Ctx = .{ .gpa = gpa, .streams = streams.items };
    const m = try measure(io, gpa, min_samples, &ctx, opTree);
    const ms = m.median_ns / 1e6;
    const mbps = @as(f64, @floatFromInt(data.len)) / 1048576.0 / (ms / 1000.0);
    out(io, "{d:.3} ms/op {d:.1} MB/s (n={d}, {s})\n", .{ ms, mbps, m.samples, if (m.converged) "converged" else "capped" });
}
