// The Deployment model of ../reference.py (the typed track), as serde structs shared by serde_yaml and
// serde-saphyr. Absent optional fields are empty (serde(default)); unknown fields would be ignored.
#![allow(dead_code)] // every field is decoded; the check reads only some
use serde::Deserialize;
use std::collections::BTreeMap;

pub type Labels = BTreeMap<String, String>;

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Deployment {
    pub api_version: String,
    pub kind: String,
    pub metadata: Metadata,
    pub spec: DeploymentSpec,
}

#[derive(Deserialize, Default)]
pub struct Metadata {
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub namespace: String,
    #[serde(default)]
    pub labels: Labels,
    #[serde(default)]
    pub annotations: Labels,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DeploymentSpec {
    pub replicas: i64,
    pub min_ready_ratio: f64,
    pub paused: bool,
    #[serde(default)]
    pub revision_history_limit: i64,
    pub selector: Selector,
    pub strategy: Strategy,
    pub template: PodTemplate,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Selector {
    pub match_labels: Labels,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Strategy {
    #[serde(rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub rolling_update: Option<RollingUpdate>,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct RollingUpdate {
    pub max_surge: String,
    pub max_unavailable: String,
}

#[derive(Deserialize, Default)]
pub struct PodTemplate {
    pub metadata: Metadata,
    pub spec: PodSpec,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct PodSpec {
    #[serde(default)]
    pub service_account_name: String,
    #[serde(default)]
    pub node_selector: Labels,
    pub containers: Vec<Container>,
    #[serde(default)]
    pub volumes: Vec<Volume>,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Container {
    pub name: String,
    pub image: String,
    pub image_pull_policy: String,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub ports: Vec<ContainerPort>,
    #[serde(default)]
    pub env: Vec<EnvVar>,
    pub resources: Resources,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ContainerPort {
    pub name: String,
    pub container_port: i64,
    pub protocol: String,
}

#[derive(Deserialize, Default)]
pub struct EnvVar {
    pub name: String,
    pub value: String,
}

#[derive(Deserialize, Default)]
pub struct Resources {
    pub limits: ResourceList,
    pub requests: ResourceList,
}

#[derive(Deserialize, Default)]
pub struct ResourceList {
    pub cpu: String,
    pub memory: String,
}

#[derive(Deserialize, Default)]
pub struct Volume {
    pub name: String,
    #[serde(default, rename = "configMap")]
    pub config_map: Option<ConfigMapRef>,
}

#[derive(Deserialize, Default)]
pub struct ConfigMapRef {
    pub name: String,
}

/// check-typed (see ../reference.py)
pub fn check_line(ds: &[Deployment]) -> String {
    let containers: Vec<&Container> = ds.iter().flat_map(|d| d.spec.template.spec.containers.iter()).collect();
    let ports: Vec<&ContainerPort> = containers.iter().flat_map(|c| c.ports.iter()).collect();
    let mut numsum = 0u64;
    for d in ds {
        numsum = numsum.wrapping_add(crate::bits(d.spec.min_ready_ratio));
    }
    format!(
        "check-typed: {} {} {} {} {} {} {} {} {} {:016x}",
        ds.len(),
        ds.iter().map(|d| d.spec.replicas).sum::<i64>(),
        containers.len(),
        ports.len(),
        ports.iter().map(|p| p.container_port).sum::<i64>(),
        containers.iter().map(|c| c.env.len()).sum::<usize>(),
        containers.iter().map(|c| c.image.chars().count()).sum::<usize>(),
        ds.iter().map(|d| d.metadata.labels.len() + d.spec.template.metadata.labels.len()).sum::<usize>(),
        ds.iter().filter(|d| d.spec.paused).count(),
        numsum
    )
}
