// The typed track's Deployment model (../reference.py), bound by YamlDotNet's Deserializer with
// CamelCaseNamingConvention (apiVersion -> ApiVersion); absent optional members keep these defaults.
public class Deployment
{
	public string ApiVersion { get; set; } = "";
	public string Kind { get; set; } = "";
	public Metadata Metadata { get; set; } = new();
	public DeploymentSpec Spec { get; set; } = new();
}

public class Metadata
{
	public string Name { get; set; } = "";
	public string Namespace { get; set; } = "";
	public Dictionary<string, string> Labels { get; set; } = new();
	public Dictionary<string, string> Annotations { get; set; } = new();
}

public class DeploymentSpec
{
	public long Replicas { get; set; }
	public double MinReadyRatio { get; set; }
	public bool Paused { get; set; }
	public long RevisionHistoryLimit { get; set; }
	public LabelSelector Selector { get; set; } = new();
	public Strategy Strategy { get; set; } = new();
	public PodTemplate Template { get; set; } = new();
}

public class LabelSelector
{
	public Dictionary<string, string> MatchLabels { get; set; } = new();
}

public class Strategy
{
	public string Type { get; set; } = "";
	public RollingUpdate? RollingUpdate { get; set; }
}

public class RollingUpdate
{
	public string MaxSurge { get; set; } = "";
	public string MaxUnavailable { get; set; } = "";
}

public class PodTemplate
{
	public Metadata Metadata { get; set; } = new();
	public PodSpec Spec { get; set; } = new();
}

public class PodSpec
{
	public string ServiceAccountName { get; set; } = "";
	public Dictionary<string, string> NodeSelector { get; set; } = new();
	public List<Container> Containers { get; set; } = new();
	public List<Volume> Volumes { get; set; } = new();
}

public class Container
{
	public string Name { get; set; } = "";
	public string Image { get; set; } = "";
	public string ImagePullPolicy { get; set; } = "";
	public List<string> Args { get; set; } = new();
	public List<ContainerPort> Ports { get; set; } = new();
	public List<EnvVar> Env { get; set; } = new();
	public Resources Resources { get; set; } = new();
}

public class ContainerPort
{
	public string Name { get; set; } = "";
	// C# forbids a member named like its class
	[YamlDotNet.Serialization.YamlMember(Alias = "containerPort")]
	public long Port { get; set; }
	public string Protocol { get; set; } = "";
}

public class EnvVar
{
	public string Name { get; set; } = "";
	public string Value { get; set; } = "";
}

public class Resources
{
	public ResourceList Limits { get; set; } = new();
	public ResourceList Requests { get; set; } = new();
}

public class ResourceList
{
	public string Cpu { get; set; } = "";
	public string Memory { get; set; } = "";
}

public class Volume
{
	public string Name { get; set; } = "";
	public ConfigMapRef? ConfigMap { get; set; }
}

public class ConfigMapRef
{
	public string Name { get; set; } = "";
}
