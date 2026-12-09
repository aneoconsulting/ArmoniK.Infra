variable "cluster_name" {
  description = "Name of the EKS cluster. Karpenter names its node role <cluster_name>-karpenter-node."
  type        = string
}

variable "discovery_tag" {
  description = "Value of the karpenter.sh/discovery tag of the subnets of the nodes Karpenter creates (use_karpenter of the vpc module), and of their security groups without security_group_ids. Null for cluster_name."
  type        = string
  default     = null
}

variable "security_group_ids" {
  description = "Security groups of the nodes Karpenter creates, such as the node security group of the eks module. Empty selects those tagged karpenter.sh/discovery = discovery_tag."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "namespace" {
  description = "Namespace of the Karpenter controller, bound to its role by EKS Pod Identity (the eks-pod-identity-agent add-on must run)."
  type        = string
  default     = "kube-system"
  nullable    = false
}

variable "chart_repository" {
  description = "Repository of the karpenter chart."
  type        = string
  default     = "oci://public.ecr.aws/karpenter"
  nullable    = false
}

variable "chart_version" {
  description = "Version of the karpenter chart, the version of Karpenter."
  type        = string
  default     = "1.14.1"
  nullable    = false
}

variable "registries" {
  description = "Registry of the images of each upstream, such as the prefix of a pull-through cache: the image keeps its upstream path and digest behind it. ecr_public: the controller (karpenter/controller)."
  type = object({
    ecr_public = optional(string, "public.ecr.aws")
  })
  default  = {}
  nullable = false
}

variable "controller_node_selector" {
  description = "Node selector of the controller pods, which must not run on the nodes Karpenter manages: a managed node group. The chart tolerates CriticalAddonsOnly."
  type        = map(string)
  nullable    = false
  validation {
    condition     = length(var.controller_node_selector) > 0
    error_message = "controller_node_selector must select a managed node group: the controller must not run on the nodes it manages."
  }
}

variable "karpenter_values" {
  description = "Values documents (YAML text) of the karpenter chart, merged in order over those of the module. The service account keeps its name: Pod Identity binds the controller role to <namespace>/karpenter."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "node_iam_role_additional_policies" {
  description = "Policies attached to the role of the nodes Karpenter creates, by name: such as the pull from a private registry. AmazonEKSWorkerNodePolicy, AmazonEKS_CNI_Policy and AmazonEC2ContainerRegistryReadOnly are attached already."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "node_class" {
  description = <<-EOT
    The EC2NodeClass of every node pool.
    * ami_alias: version of the AL2023 AMI family, such as al2023@latest or al2023@v20251120: the user data and the
      root volume are those of AL2023.
    * volume_size: root volume, gp3, encrypted with the AWS managed key.
    * user_data: MIME multipart user data run before the node joins. The default raises fs.inotify.max_user_instances,
      which pods watched by fluent-bit exhaust, as the node groups of the eks module do.
  EOT
  type = object({
    ami_alias   = optional(string, "al2023@latest")
    volume_size = optional(string, "50Gi")
    user_data = optional(string, <<-EOT
      MIME-Version: 1.0
      Content-Type: multipart/mixed; boundary="//"

      --//
      Content-Type: text/x-shellscript; charset="us-ascii"

      #!/bin/bash
      echo fs.inotify.max_user_instances=8192 > /etc/sysctl.d/99-inotify.conf
      sysctl --system
      --//--
    EOT
    )
  })
  default  = {}
  nullable = false
  validation {
    condition     = startswith(var.node_class.ami_alias, "al2023@")
    error_message = "node_class.ami_alias must be an AL2023 alias (al2023@<version>): the default user_data and the root volume /dev/xvda are those of AL2023."
  }
}

variable "pool_label" {
  description = "Label key carrying the name of the node pool on its nodes, and taint key of the tainted pools."
  type        = string
  default     = "armonik.aneo.fr/node-pool"
  nullable    = false
}

variable "startup_taints" {
  description = "Taints of every node at its creation, removed by the component that waits on them, such as node.cilium.io/agent-not-ready (key, value, effect), removed by the Cilium agent once the node network is ready. Karpenter does not count them against the pending pods."
  type = list(object({
    key    = string
    value  = optional(string)
    effect = string
  }))
  default  = []
  nullable = false
}

variable "node_pools" {
  description = <<-EOT
    Node pools, by name. Pods select one with the node_selector and tolerations of the node_pools output.
    * capacity_types: on-demand, spot, or both (spot first).
    * instance_categories, min_generation, min_cpu: the instance types Karpenter may pick, such as c, m, r of the 6th
      generation or later with 2 vCPUs or more.
    * architectures: amd64, arm64.
    * taint: taint the nodes, so only the pods tolerating it run there.
    * limits: total resources of the pool, such as { cpu = "1000" }.
    * consolidation_policy, consolidate_after: when Karpenter removes or replaces a node, WhenEmpty or
      WhenEmptyOrUnderutilized, after this long. Pods annotated karpenter.sh/do-not-disrupt keep their node.
    * zones: availability zones (names, such as eu-west-3a) of the nodes, null for every zone of the subnets, such
      as the zone of a single-zone storage the pods call.
  EOT
  type = map(object({
    capacity_types       = optional(list(string), ["on-demand"])
    instance_categories  = optional(list(string), ["c", "m", "r"])
    min_generation       = optional(number, 5)
    min_cpu              = optional(number, 2)
    architectures        = optional(list(string), ["amd64"])
    taint                = optional(bool, false)
    limits               = optional(map(string), { cpu = "100" })
    consolidation_policy = optional(string, "WhenEmptyOrUnderutilized")
    consolidate_after    = optional(string, "5m")
    zones                = optional(list(string))
  }))
  default  = { default = {} }
  nullable = false
  validation {
    condition     = alltrue([for name in keys(var.node_pools) : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", name))])
    error_message = "Node pool names must be lowercase alphanumeric with hyphens."
  }
  validation {
    condition     = alltrue([for p in values(var.node_pools) : contains(["WhenEmpty", "WhenEmptyOrUnderutilized"], p.consolidation_policy)])
    error_message = "consolidation_policy must be WhenEmpty or WhenEmptyOrUnderutilized."
  }
}

variable "timeout" {
  description = "Seconds Helm waits for each release: for the controller to be ready, and on destroy for Karpenter to terminate the nodes of the node pools before the controller goes."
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
