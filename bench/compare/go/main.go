// Go YAML benchmark: go-yamlbench <mode> <input> <min-samples>    (or go-yamlbench <impl>-suite <listfile>)
//
// Three libraries: go.yaml.in/yaml/v4 (yamlv4, the YAML organization's continuation of go-yaml, its
// v4 API: NewLoader/NewDumper with WithV4Defaults), gopkg.in/yaml.v3 (yamlv3, the legacy baseline:
// Decoder/Encoder) and github.com/goccy/go-yaml (goccy). None has a public event API (yaml v4's
// parser is internal), so there is no events mode.
//
//	<lib>-tree       every document into the library's tree: yaml.Node (v4: Loader.Load(&node), which
//	                 composes and resolves; v3: Decoder.Decode(&node)), prints check-text with
//	                 aliases followed; goccy: parser.ParseBytes into an ast.File, whose scalar nodes
//	                 are already typed (IntegerNode, BoolNode, ...), prints check-value
//	<lib>-native     every document into an `any` (maps as map[string]any, numbers as int/uint64/
//	                 float64), check-value
//	<lib>-typed      every document into the Deployment of typed.go (deployments.yaml only)
//	<lib>-emit       the `any` values parsed (untimed) from the input, back to YAML text: v4 Dumper
//	                 (WithV4Defaults), v3 Encoder, goccy Marshal per document ("---" before each);
//	                 MB/s of the emitted text. The check parses the text again into `any`.
//	<lib>-roundtrip  parse into `any` + emit, timed together (MB/s of the input)
//	goccy-preserve   parser.ParseBytes with parser.ParseComments, then ast.File.String() (its comment
//	                 and style keeping printer); also prints identical: 1|0 (output == input); the
//	                 check parses the output again into an ast.File (check-value as goccy-tree).
//	<lib>-suite      yaml-test-suite accept/reject (../suite.py) through the tree API
//
// An input is a .yaml file or a .batch file (YAML streams separated by NUL bytes, split before
// timing; one run handles every stream once). Prints the check line (see ../reference.py) first.
// Exit 1: parse error; 2: usage; 3: the mode does not apply. Timings follow the shared rule (see
// measure and ../run.sh).
package main

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	goccy "github.com/goccy/go-yaml"
	"github.com/goccy/go-yaml/ast"
	"github.com/goccy/go-yaml/parser"
	yaml4 "go.yaml.in/yaml/v4"
	yaml3 "gopkg.in/yaml.v3"
)

// measure warms up for at least 1 s (at least one run), then times single runs until at least
// minSamples were taken and at least 60% lie within ±10% of their median ("converged"), or 10 s of
// measuring or 1000 samples have passed. Returns the median sample in ns.
func measure(minSamples int, op func()) (median float64, n int, converged bool) {
	warm := time.Now()
	for {
		op()
		if time.Since(warm) >= time.Second {
			break
		}
	}
	start := time.Now()
	var samples []float64
	for {
		t0 := time.Now()
		op()
		samples = append(samples, float64(time.Since(t0).Nanoseconds()))
		sorted := append([]float64(nil), samples...)
		sort.Float64s(sorted)
		n = len(sorted)
		if n%2 == 1 {
			median = sorted[n/2]
		} else {
			median = (sorted[n/2-1] + sorted[n/2]) / 2
		}
		if n >= minSamples {
			within := 0
			for _, s := range samples {
				if s >= median*0.9 && s <= median*1.1 {
					within++
				}
			}
			if float64(within) >= 0.6*float64(n) {
				return median, n, true
			}
		}
		if n >= 1000 || time.Since(start) >= 10*time.Second {
			return median, n, false
		}
	}
}

func printResult(median float64, n int, converged bool, bytes int) {
	ms := median / 1e6
	state := "capped"
	if converged {
		state = "converged"
	}
	fmt.Printf("%.3f ms/op %.1f MB/s (n=%d, %s)\n", ms, float64(bytes)/1048576.0/(ms/1000.0), n, state)
}

// numBits is the bit pattern of a float64, -0 counted as +0
func numBits(f float64) uint64 { return math.Float64bits(f + 0.0) }

func isNullText(s string) bool {
	return s == "" || s == "~" || s == "null" || s == "Null" || s == "NULL"
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, "parse error:", err)
	os.Exit(1)
}

// ---- check-text over yaml.Node trees (v4 and v3), aliases followed ----

type textCheck struct{ docs, maps, seqs, scalars, nulls, chars int }

func (c *textCheck) line() string {
	return fmt.Sprintf("check-text: %d %d %d %d %d %d", c.docs, c.maps, c.seqs, c.scalars, c.nulls, c.chars)
}

func (c *textCheck) scalar(value string, plain bool) {
	c.scalars++
	if plain && isNullText(value) {
		c.nulls++
	} else {
		c.chars += utf8.RuneCountInString(value)
	}
}

func (c *textCheck) walk4(n *yaml4.Node) {
	switch n.Kind {
	case yaml4.DocumentNode:
		c.docs++
	case yaml4.MappingNode:
		c.maps++
	case yaml4.SequenceNode:
		c.seqs++
	case yaml4.ScalarNode:
		c.scalar(n.Value, n.Style&(yaml4.DoubleQuotedStyle|yaml4.SingleQuotedStyle|yaml4.LiteralStyle|yaml4.FoldedStyle) == 0)
	case yaml4.AliasNode:
		c.walk4(n.Alias)
	}
	for _, x := range n.Content {
		c.walk4(x)
	}
}

func (c *textCheck) walk3(n *yaml3.Node) {
	switch n.Kind {
	case yaml3.DocumentNode:
		c.docs++
	case yaml3.MappingNode:
		c.maps++
	case yaml3.SequenceNode:
		c.seqs++
	case yaml3.ScalarNode:
		c.scalar(n.Value, n.Style&(yaml3.DoubleQuotedStyle|yaml3.SingleQuotedStyle|yaml3.LiteralStyle|yaml3.FoldedStyle) == 0)
	case yaml3.AliasNode:
		c.walk3(n.Alias)
	}
	for _, x := range n.Content {
		c.walk3(x)
	}
}

// ---- check-value over native values and goccy's typed AST ----

type valueCheck struct {
	docs, maps, seqs, keys, strings, numbers, trues, falses, nulls, others, chars int
	numsum                                                                        uint64
}

func (c *valueCheck) line() string {
	return fmt.Sprintf("check-value: %d %d %d %d %d %d %d %d %d %d %d %016x", c.docs, c.maps, c.seqs, c.keys,
		c.strings, c.numbers, c.trues, c.falses, c.nulls, c.others, c.chars, c.numsum)
}

func (c *valueCheck) number(f float64) {
	c.numbers++
	c.numsum += numBits(f)
}

func (c *valueCheck) str(s string) {
	c.strings++
	c.chars += utf8.RuneCountInString(s)
}

func (c *valueCheck) boolean(b bool) {
	if b {
		c.trues++
	} else {
		c.falses++
	}
}

func (c *valueCheck) walk(v any) {
	switch x := v.(type) {
	case map[string]any:
		c.maps++
		c.keys += len(x)
		for _, e := range x {
			c.walk(e)
		}
	case map[any]any:
		c.maps++
		c.keys += len(x)
		for _, e := range x {
			c.walk(e)
		}
	case []any:
		c.seqs++
		for _, e := range x {
			c.walk(e)
		}
	case string:
		c.str(x)
	case bool:
		c.boolean(x)
	case nil:
		c.nulls++
	case int:
		c.number(float64(x))
	case int64:
		c.number(float64(x))
	case uint64:
		c.number(float64(x))
	case uint:
		c.number(float64(x))
	case float64:
		c.number(x)
	default:
		c.others++
	}
}

// goccyWalk walks one document of goccy's AST; anchors maps names to their nodes so aliases are
// followed (an alias always comes after its anchor)
func (c *valueCheck) goccyWalk(n ast.Node, anchors map[string]ast.Node) {
	switch x := n.(type) {
	case nil:
		c.nulls++
	case *ast.NullNode:
		c.nulls++
	case *ast.StringNode:
		c.str(x.Value)
	case *ast.LiteralNode:
		c.str(x.Value.Value)
	case *ast.IntegerNode:
		switch i := x.Value.(type) {
		case int64:
			c.number(float64(i))
		case uint64:
			c.number(float64(i))
		default:
			c.others++
		}
	case *ast.FloatNode:
		c.number(x.Value)
	case *ast.InfinityNode:
		c.number(x.Value)
	case *ast.NanNode:
		c.number(math.NaN())
	case *ast.BoolNode:
		c.boolean(x.Value)
	case *ast.MappingNode:
		c.maps++
		c.keys += len(x.Values)
		for _, mv := range x.Values {
			c.goccyKey(mv.Key, anchors)
			c.goccyWalk(mv.Value, anchors)
		}
	case *ast.MappingValueNode: // a mapping of one entry
		c.maps++
		c.keys++
		c.goccyKey(x.Key, anchors)
		c.goccyWalk(x.Value, anchors)
	case *ast.SequenceNode:
		c.seqs++
		for _, v := range x.Values {
			c.goccyWalk(v, anchors)
		}
	case *ast.AnchorNode:
		anchors[x.Name.GetToken().Value] = x.Value
		c.goccyWalk(x.Value, anchors)
	case *ast.AliasNode:
		target, ok := anchors[x.Value.GetToken().Value]
		if !ok {
			c.others++
			return
		}
		c.goccyWalk(target, anchors)
	case *ast.TagNode:
		switch x.Value.(type) {
		case *ast.MappingNode, *ast.MappingValueNode, *ast.SequenceNode:
			c.goccyWalk(x.Value, anchors)
		default:
			c.others++
		}
	default:
		c.others++
	}
}

// goccyKey records the anchors a mapping key defines (keys are counted, not walked)
func (c *valueCheck) goccyKey(n ast.Node, anchors map[string]ast.Node) {
	if a, ok := n.(*ast.AnchorNode); ok {
		anchors[a.Name.GetToken().Value] = a.Value
	}
}

// ---- The operations ----

func v4Docs[T any](data []byte) []T {
	l, err := yaml4.NewLoader(bytes.NewReader(data), yaml4.WithV4Defaults())
	if err != nil {
		fail(err)
	}
	var out []T
	for {
		var v T
		err := l.Load(&v)
		if err == io.EOF {
			return out
		}
		if err != nil {
			fail(err)
		}
		out = append(out, v)
	}
}

func v3Docs[T any](data []byte) []T {
	d := yaml3.NewDecoder(bytes.NewReader(data))
	var out []T
	for {
		var v T
		err := d.Decode(&v)
		if err == io.EOF {
			return out
		}
		if err != nil {
			fail(err)
		}
		out = append(out, v)
	}
}

func goccyDocs[T any](data []byte) []T {
	d := goccy.NewDecoder(bytes.NewReader(data))
	var out []T
	for {
		var v T
		err := d.Decode(&v)
		if err == io.EOF {
			return out
		}
		if err != nil {
			fail(err)
		}
		out = append(out, v)
	}
}

func goccyFile(data []byte, mode parser.Mode) *ast.File {
	f, err := parser.ParseBytes(data, mode)
	if err != nil {
		fail(err)
	}
	return f
}

func v4Emit(docs []any) []byte {
	var buf bytes.Buffer
	d, err := yaml4.NewDumper(&buf, yaml4.WithV4Defaults())
	if err != nil {
		fail(err)
	}
	for _, v := range docs {
		if err := d.Dump(v); err != nil {
			fail(err)
		}
	}
	if err := d.Close(); err != nil {
		fail(err)
	}
	return buf.Bytes()
}

func v3Emit(docs []any) []byte {
	var buf bytes.Buffer
	e := yaml3.NewEncoder(&buf)
	for _, v := range docs {
		if err := e.Encode(v); err != nil {
			fail(err)
		}
	}
	if err := e.Close(); err != nil {
		fail(err)
	}
	return buf.Bytes()
}

func goccyEmit(docs []any) []byte {
	var buf bytes.Buffer
	for _, v := range docs {
		out, err := goccy.Marshal(v)
		if err != nil {
			fail(err)
		}
		buf.WriteString("---\n")
		buf.Write(out)
	}
	return buf.Bytes()
}

func valueLine(streams [][]byte, load func([]byte) []any) string {
	var c valueCheck
	for _, s := range streams {
		for _, d := range load(s) {
			c.docs++
			c.walk(d)
		}
	}
	return c.line()
}

func goccyTreeLine(streams [][]byte) string {
	var c valueCheck
	for _, s := range streams {
		for _, d := range goccyFile(s, 0).Docs {
			c.docs++
			c.goccyWalk(d.Body, map[string]ast.Node{})
		}
	}
	return c.line()
}

type library struct {
	native func([]byte) []any
	emit   func([]any) []byte
	typed  func([]byte) []Deployment
}

var libraries = map[string]library{
	"yamlv4": {v4Docs[any], v4Emit, v4Docs[Deployment]},
	"yamlv3": {v3Docs[any], v3Emit, v3Docs[Deployment]},
	"goccy":  {goccyDocs[any], goccyEmit, goccyDocs[Deployment]},
}

// ---- Suite ----

func accepts(impl string, data []byte) (ok bool) {
	defer func() {
		if recover() != nil {
			ok = false
		}
	}()
	switch impl {
	case "yamlv4":
		l, err := yaml4.NewLoader(bytes.NewReader(data), yaml4.WithV4Defaults())
		if err != nil {
			return false
		}
		for {
			var n yaml4.Node
			err := l.Load(&n)
			if err == io.EOF {
				return true
			}
			if err != nil {
				return false
			}
		}
	case "yamlv3":
		d := yaml3.NewDecoder(bytes.NewReader(data))
		for {
			var n yaml3.Node
			err := d.Decode(&n)
			if err == io.EOF {
				return true
			}
			if err != nil {
				return false
			}
		}
	case "goccy":
		_, err := parser.ParseBytes(data, 0)
		return err == nil
	}
	os.Exit(3)
	return false
}

func suite(impl, listfile string) {
	list, err := os.ReadFile(listfile)
	if err != nil {
		fail(err)
	}
	out := bufio.NewWriter(os.Stdout)
	for _, dir := range strings.Split(string(list), "\n") {
		if dir == "" {
			continue
		}
		fmt.Fprintf(out, "=== %s\n", dir)
		out.Flush()
		data, err := os.ReadFile(filepath.Join(dir, "in.yaml"))
		status := "error"
		if err == nil && accepts(impl, data) {
			status = "ok"
		}
		fmt.Fprintf(out, "+++ %s\n", status)
		out.Flush()
	}
}

func main() {
	if len(os.Args) >= 3 && strings.HasSuffix(os.Args[1], "-suite") {
		suite(strings.TrimSuffix(os.Args[1], "-suite"), os.Args[2])
		return
	}
	if len(os.Args) != 4 {
		fmt.Fprintln(os.Stderr, "usage: go-yamlbench <mode> <input> <min-samples>")
		os.Exit(2)
	}
	mode, path := os.Args[1], os.Args[2]
	n := 5
	fmt.Sscan(os.Args[3], &n)
	data, err := os.ReadFile(path)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	var streams [][]byte
	if strings.HasSuffix(path, ".batch") {
		for _, s := range bytes.Split(data, []byte{0}) {
			if len(s) > 0 {
				streams = append(streams, s)
			}
		}
	} else {
		streams = [][]byte{data}
	}
	size := 0
	for _, s := range streams {
		size += len(s)
	}
	dash := strings.LastIndex(mode, "-")
	if dash < 0 {
		os.Exit(3)
	}
	impl, track := mode[:dash], mode[dash+1:]
	lib, ok := libraries[impl]
	if !ok {
		os.Exit(3)
	}
	var op func()
	opBytes := size
	switch track {
	case "tree":
		switch impl {
		case "yamlv4":
			var c textCheck
			for _, s := range streams {
				for _, d := range v4Docs[yaml4.Node](s) {
					c.walk4(&d)
				}
			}
			fmt.Println(c.line())
			op = func() {
				for _, s := range streams {
					v4Docs[yaml4.Node](s)
				}
			}
		case "yamlv3":
			var c textCheck
			for _, s := range streams {
				for _, d := range v3Docs[yaml3.Node](s) {
					c.walk3(&d)
				}
			}
			fmt.Println(c.line())
			op = func() {
				for _, s := range streams {
					v3Docs[yaml3.Node](s)
				}
			}
		default:
			fmt.Println(goccyTreeLine(streams))
			op = func() {
				for _, s := range streams {
					goccyFile(s, 0)
				}
			}
		}
	case "native":
		fmt.Println(valueLine(streams, lib.native))
		op = func() {
			for _, s := range streams {
				lib.native(s)
			}
		}
	case "typed":
		if !strings.HasPrefix(filepath.Base(path), "deployments.") {
			os.Exit(3)
		}
		var all []Deployment
		for _, s := range streams {
			all = append(all, lib.typed(s)...)
		}
		fmt.Println(typedLine(all))
		op = func() {
			for _, s := range streams {
				lib.typed(s)
			}
		}
	case "emit", "roundtrip":
		var outs [][]byte
		outSize := 0
		for _, s := range streams {
			o := lib.emit(lib.native(s))
			outs = append(outs, o)
			outSize += len(o)
		}
		fmt.Println(valueLine(outs, lib.native))
		if track == "emit" {
			parsed := make([][]any, len(streams))
			for i, s := range streams {
				parsed[i] = lib.native(s)
			}
			opBytes = outSize
			op = func() {
				for _, p := range parsed {
					lib.emit(p)
				}
			}
		} else {
			op = func() {
				for _, s := range streams {
					lib.emit(lib.native(s))
				}
			}
		}
	case "preserve":
		if impl != "goccy" {
			os.Exit(3)
		}
		var outs [][]byte
		identical := 1
		for _, s := range streams {
			o := []byte(goccyFile(s, parser.ParseComments).String())
			if !bytes.Equal(o, s) {
				identical = 0
			}
			outs = append(outs, o)
		}
		fmt.Println(goccyTreeLine(outs))
		fmt.Printf("identical: %d\n", identical)
		op = func() {
			for _, s := range streams {
				_ = goccyFile(s, parser.ParseComments).String()
			}
		}
	default:
		os.Exit(3)
	}
	median, samples, converged := measure(n, op)
	printResult(median, samples, converged, opBytes)
}
