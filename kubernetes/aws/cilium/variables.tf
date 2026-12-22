variable "cluster_name" {
  description = "EKS cluster, created with the VPC CNI add-on disabled (vpc_cni_enabled = false of the eks module), and kube-proxy too when kube_proxy_replacement is true. Also the cluster name of Cilium, which tags its ENIs with it: at most 32 lower case alphanumeric characters and '-'."
  type        = string
}

variable "cluster_endpoint" {
  description = "Endpoint of the Kubernetes API (https://...). The agents reach the API through it rather than through the kubernetes Service, which they implement themselves without kube-proxy."
  type        = string
}

variable "native_routing_cidr" {
  description = "CIDR of the VPC: the pods take their IPs from it (ENI mode), so traffic inside it is routed as is."
  type        = string
}

variable "namespace" {
  description = "Namespace of the release and of the operator service account."
  type        = string
  default     = "kube-system"
  nullable    = false
}

variable "chart_repository" {
  description = "Helm repository of the cilium chart."
  type        = string
  default     = "https://helm.cilium.io"
  nullable    = false
}

variable "chart_version" {
  description = "Version of the cilium chart, also the version of its images."
  type        = string
  default     = "1.20.4"
  nullable    = false
}

variable "image_registry" {
  description = "Registry serving the quay.io images (quay.io itself, or an ECR pull-through cache of it): <image_registry>/cilium/<image>. The chart pins their digests."
  type        = string
  default     = "quay.io"
  nullable    = false
}

variable "kube_proxy_replacement" {
  description = "Services, NodePorts and load balancing in eBPF instead of kube-proxy. Set kube_proxy_enabled = false on the eks module with it."
  type        = bool
  default     = true
  nullable    = false
}

variable "masquerade" {
  description = "Source NAT of the pod traffic leaving native_routing_cidr to the node IP. Not needed when the nodes sit in private subnets behind a NAT gateway: the pod IPs are VPC IPs, which the gateway translates."
  type        = bool
  default     = false
  nullable    = false
}

variable "node_selector" {
  description = "Node selector of the Deployments of the release: the operator and Hubble (relay, UI), such as the managed node group of the cluster. The agent DaemonSet runs on every node"
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "tolerations" {
  description = "Tolerations of the Deployments of the release (operator, Hubble relay and UI) for the taints of the nodes of node_selector. The operator keeps those of the chart, among them the agent_not_ready_taint: it must run before the agents, which wait for the IPs it gives the nodes"
  type = list(object({
    key      = optional(string)
    operator = optional(string)
    value    = optional(string)
    effect   = optional(string)
  }))
  default  = []
  nullable = false
}

variable "hubble" {
  description = <<-EOT
    Hubble, the flow observability of Cilium.
    * relay: the cluster-wide flow API (hubble CLI, UI).
    * ui: the web UI, behind the relay.
    * metrics: the flow metrics the agents export on port 9965, for Prometheus. Empty disables them.
  EOT
  type = object({
    relay   = optional(bool, true)
    ui      = optional(bool, false)
    metrics = optional(list(string), ["dns", "drop", "tcp", "flow", "port-distribution", "icmp", "httpV2:exemplars=true;labelsContext=source_namespace,destination_namespace"])
  })
  default  = {}
  nullable = false
}

variable "values" {
  description = "Values of the cilium chart, merged in order over those of the module."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "timeout" {
  description = "Seconds the release waits for the agents and the operator to be ready. The agents need nodes: on a new cluster they come with the node groups, created alongside."
  type        = number
  default     = 1200
  nullable    = false
}

variable "tags" {
  description = "Tags of the AWS resources."
  type        = map(string)
  default     = {}
  nullable    = false
}
