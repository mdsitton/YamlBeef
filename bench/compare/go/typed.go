package main

import "fmt"

// The Deployment model of ../reference.py (the typed track), shared by yaml.v4, yaml.v3 and goccy
// through their `yaml` tags. Absent optional fields stay empty; unknown fields would be ignored.

type Deployment struct {
	APIVersion string         `yaml:"apiVersion"`
	Kind       string         `yaml:"kind"`
	Metadata   Metadata       `yaml:"metadata"`
	Spec       DeploymentSpec `yaml:"spec"`
}

type Metadata struct {
	Name        string            `yaml:"name"`
	Namespace   string            `yaml:"namespace"`
	Labels      map[string]string `yaml:"labels"`
	Annotations map[string]string `yaml:"annotations"`
}

type DeploymentSpec struct {
	Replicas             int64       `yaml:"replicas"`
	MinReadyRatio        float64     `yaml:"minReadyRatio"`
	Paused               bool        `yaml:"paused"`
	RevisionHistoryLimit int64       `yaml:"revisionHistoryLimit"`
	Selector             Selector    `yaml:"selector"`
	Strategy             Strategy    `yaml:"strategy"`
	Template             PodTemplate `yaml:"template"`
}

type Selector struct {
	MatchLabels map[string]string `yaml:"matchLabels"`
}

type Strategy struct {
	Type          string         `yaml:"type"`
	RollingUpdate *RollingUpdate `yaml:"rollingUpdate"`
}

type RollingUpdate struct {
	MaxSurge       string `yaml:"maxSurge"`
	MaxUnavailable string `yaml:"maxUnavailable"`
}

type PodTemplate struct {
	Metadata Metadata `yaml:"metadata"`
	Spec     PodSpec  `yaml:"spec"`
}

type PodSpec struct {
	ServiceAccountName string            `yaml:"serviceAccountName"`
	NodeSelector       map[string]string `yaml:"nodeSelector"`
	Containers         []Container       `yaml:"containers"`
	Volumes            []Volume          `yaml:"volumes"`
}

type Container struct {
	Name            string          `yaml:"name"`
	Image           string          `yaml:"image"`
	ImagePullPolicy string          `yaml:"imagePullPolicy"`
	Args            []string        `yaml:"args"`
	Ports           []ContainerPort `yaml:"ports"`
	Env             []EnvVar        `yaml:"env"`
	Resources       Resources       `yaml:"resources"`
}

type ContainerPort struct {
	Name          string `yaml:"name"`
	ContainerPort int64  `yaml:"containerPort"`
	Protocol      string `yaml:"protocol"`
}

type EnvVar struct {
	Name  string `yaml:"name"`
	Value string `yaml:"value"`
}

type Resources struct {
	Limits   ResourceList `yaml:"limits"`
	Requests ResourceList `yaml:"requests"`
}

type ResourceList struct {
	CPU    string `yaml:"cpu"`
	Memory string `yaml:"memory"`
}

type Volume struct {
	Name      string        `yaml:"name"`
	ConfigMap *ConfigMapRef `yaml:"configMap"`
}

type ConfigMapRef struct {
	Name string `yaml:"name"`
}

// typedLine is check-typed (see ../reference.py)
func typedLine(ds []Deployment) string {
	var replicas, containers, ports, portSum, env, image, labels, paused int64
	var numsum uint64
	for _, d := range ds {
		replicas += d.Spec.Replicas
		labels += int64(len(d.Metadata.Labels) + len(d.Spec.Template.Metadata.Labels))
		if d.Spec.Paused {
			paused++
		}
		numsum += numBits(d.Spec.MinReadyRatio)
		for _, c := range d.Spec.Template.Spec.Containers {
			containers++
			env += int64(len(c.Env))
			image += int64(len([]rune(c.Image)))
			for _, p := range c.Ports {
				ports++
				portSum += p.ContainerPort
			}
		}
	}
	return fmt.Sprintf("check-typed: %d %d %d %d %d %d %d %d %d %016x", len(ds), replicas, containers, ports, portSum,
		env, image, labels, paused, numsum)
}
