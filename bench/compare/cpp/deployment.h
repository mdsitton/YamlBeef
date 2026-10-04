// The typed track's Deployment model (../reference.py), shared by the C++ harnesses, and its check line.
#pragma once
#include <cstdint>
#include <map>
#include <string>
#include <vector>

struct Metadata
{
	std::string name, namespace_;
	std::map<std::string, std::string> labels, annotations;
};
struct ContainerPort
{
	std::string name;
	int64_t containerPort = 0;
	std::string protocol;
};
struct EnvVar
{
	std::string name, value;
};
struct ResourceList
{
	std::string cpu, memory;
};
struct Resources
{
	ResourceList limits, requests;
};
struct Container
{
	std::string name, image, imagePullPolicy;
	std::vector<std::string> args;
	std::vector<ContainerPort> ports;
	std::vector<EnvVar> env;
	Resources resources;
};
struct Volume
{
	std::string name;
	bool hasConfigMap = false;
	std::string configMapName;
};
struct PodSpec
{
	std::string serviceAccountName;
	std::map<std::string, std::string> nodeSelector;
	std::vector<Container> containers;
	std::vector<Volume> volumes;
};
struct PodTemplate
{
	Metadata metadata;
	PodSpec spec;
};
struct RollingUpdate
{
	std::string maxSurge, maxUnavailable;
};
struct Strategy
{
	std::string type;
	bool hasRollingUpdate = false;
	RollingUpdate rollingUpdate;
};
struct DeploymentSpec
{
	int64_t replicas = 0;
	double minReadyRatio = 0;
	bool paused = false;
	int64_t revisionHistoryLimit = 0;
	std::map<std::string, std::string> matchLabels;
	Strategy strategy;
	PodTemplate template_;
};
struct Deployment
{
	std::string apiVersion, kind;
	Metadata metadata;
	DeploymentSpec spec;
};

static long utf8_count(const std::string &s)
{
	long n = 0;
	for (unsigned char c : s)
		n += (c & 0xC0) != 0x80;
	return n;
}

static void print_typed_check(const std::vector<Deployment> &ds)
{
	long replicas = 0, containers = 0, ports = 0, portsum = 0, envs = 0, chars = 0, labels = 0, paused = 0;
	uint64_t numsum = 0;
	for (const Deployment &d : ds)
	{
		replicas += d.spec.replicas;
		labels += (long)d.metadata.labels.size() + (long)d.spec.template_.metadata.labels.size();
		paused += d.spec.paused;
		double r = d.spec.minReadyRatio + 0.0;
		uint64_t bits;
		memcpy(&bits, &r, sizeof bits);
		numsum += bits;
		for (const Container &c : d.spec.template_.spec.containers)
		{
			containers++;
			ports += (long)c.ports.size();
			for (const ContainerPort &p : c.ports)
				portsum += p.containerPort;
			envs += (long)c.env.size();
			chars += utf8_count(c.image);
		}
	}
	printf("check-typed: %zu %ld %ld %ld %ld %ld %ld %ld %ld %016llx\n", ds.size(), replicas, containers, ports, portsum,
		envs, chars, labels, paused, (unsigned long long)numsum);
	fflush(stdout);
}
