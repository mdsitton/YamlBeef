using System;
using System.Collections;
using YamlBeef;

namespace YamlBeefBench;

/// The typed track's Deployment model (../../reference.py, ../cpp/deployment.h) as [YamlObject] types,
/// and its check line.
[YamlObject]
class Metadata
{
	public String name ~ delete _;
	[YamlName("namespace")]
	public String ns ~ delete _;
	public Dictionary<String, String> labels ~ DeleteDictionaryAndKeysAndValues!(_);
	public Dictionary<String, String> annotations ~ DeleteDictionaryAndKeysAndValues!(_);
}

[YamlObject]
class ContainerPort
{
	public String name ~ delete _;
	public int64 containerPort;
	public String protocol ~ delete _;
}

[YamlObject]
class EnvVar
{
	public String name ~ delete _;
	public String value ~ delete _;
}

[YamlObject]
class ResourceList
{
	public String cpu ~ delete _;
	public String memory ~ delete _;
}

[YamlObject]
class Resources
{
	public ResourceList limits ~ delete _;
	public ResourceList requests ~ delete _;
}

[YamlObject]
class Container
{
	public String name ~ delete _;
	public String image ~ delete _;
	public String imagePullPolicy ~ delete _;
	public List<String> args ~ DeleteContainerAndItems!(_);
	public List<ContainerPort> ports ~ DeleteContainerAndItems!(_);
	public List<EnvVar> env ~ DeleteContainerAndItems!(_);
	public Resources resources ~ delete _;
}

[YamlObject]
class ConfigMapRef
{
	public String name ~ delete _;
}

[YamlObject]
class Volume
{
	public String name ~ delete _;
	public ConfigMapRef configMap ~ delete _;
}

[YamlObject]
class PodSpec
{
	public String serviceAccountName ~ delete _;
	public Dictionary<String, String> nodeSelector ~ DeleteDictionaryAndKeysAndValues!(_);
	public List<Container> containers ~ DeleteContainerAndItems!(_);
	public List<Volume> volumes ~ DeleteContainerAndItems!(_);
}

[YamlObject]
class PodTemplate
{
	public Metadata metadata ~ delete _;
	public PodSpec spec ~ delete _;
}

[YamlObject]
class RollingUpdate
{
	public String maxSurge ~ delete _;
	public String maxUnavailable ~ delete _;
}

[YamlObject]
class Strategy
{
	public String type ~ delete _;
	public RollingUpdate rollingUpdate ~ delete _;
}

[YamlObject]
class Selector
{
	public Dictionary<String, String> matchLabels ~ DeleteDictionaryAndKeysAndValues!(_);
}

[YamlObject]
class DeploymentSpec
{
	public int64 replicas;
	public double minReadyRatio;
	public bool paused;
	public int64 revisionHistoryLimit;
	public Selector selector ~ delete _;
	public Strategy strategy ~ delete _;
	public PodTemplate template ~ delete _;
}

[YamlObject]
class Deployment
{
	public String apiVersion ~ delete _;
	public String kind ~ delete _;
	public Metadata metadata ~ delete _;
	public DeploymentSpec spec ~ delete _;
}

static class Typed
{
	static int Count(Dictionary<String, String> map) => map != null ? map.Count : 0;

	static int Count<T>(List<T> list) => list != null ? list.Count : 0;

	/// The check line: `check-typed: <deployments> <replicas> <containers> <ports> <port sum> <env>
	/// <image code points> <labels> <paused> <minReadyRatio bits sum, hex>`.
	public static void PrintCheck(List<Deployment> deployments)
	{
		int64 replicas = 0;
		int64 containers = 0;
		int64 ports = 0;
		int64 portSum = 0;
		int64 env = 0;
		int64 chars = 0;
		int64 labels = 0;
		int64 paused = 0;
		uint64 numSum = 0;
		for (let d in deployments)
		{
			let spec = d.spec;
			replicas += spec.replicas;
			labels += Count(d.metadata?.labels);
			if (spec.template?.metadata != null)
				labels += Count(spec.template.metadata.labels);
			if (spec.paused)
				paused++;
			double ratio = spec.minReadyRatio + 0.0;
			numSum &+= *(uint64*)&ratio;
			if (spec.template?.spec?.containers == null)
				continue;
			for (let c in spec.template.spec.containers)
			{
				containers++;
				ports += Count(c.ports);
				if (c.ports != null)
				{
					for (let p in c.ports)
						portSum += p.containerPort;
				}
				env += Count(c.env);
				if (c.image != null)
				{
					for (let ch in c.image.DecodedChars)
						chars++;
				}
			}
		}
		Console.WriteLine(scope String()..AppendF("check-typed: {} {} {} {} {} {} {} {} {} {:x16}", deployments.Count, replicas, containers, ports, portSum,
			env, chars, labels, paused, numSum));
	}

	/// Every document of `text` read into a new Deployment.
	public static bool Read(StringView text, List<Deployment> deployments)
	{
		if (YamlSerializer.ReadAll(text, deployments) case .Err(let error))
		{
			Console.Error.WriteLine(scope $"{error.mLine}:{error.mColumn}: {error.mPath}: {error.mMessage}");
			return false;
		}
		return true;
	}
}
