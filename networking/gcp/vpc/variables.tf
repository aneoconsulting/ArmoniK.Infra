variable "name" {
  description = "Name of the VPC"
  type        = string
}

variable "auto_create_subnetworks" {
  description = "Creation of a subnet for each region automatically"
  type        = bool
  default     = false
}

variable "routing_mode" {
  description = "The network-wide routing mode to use"
  type        = string
  default     = "GLOBAL"
  validation {
    condition     = contains(["GLOBAL", "REGIONAL"], var.routing_mode)
    error_message = "Valid values for \"routing_mode\" are: \"GLOBAL\" | \"REGIONAL\"."
  }
}

variable "mtu" {
  description = "Maximum Transmission Unit in bytes"
  type        = number
  default     = 1460
  validation {
    condition     = 1300 <= var.mtu && var.mtu <= 8896
    error_message = "The minimum value for \"mtu\" field is 1300 and the maximum value is 8896 bytes (jumbo frames)."
  }
}

variable "enable_ula_internal_ipv6" {
  description = "Enable ULA internal ipv6 on this network"
  type        = bool
  default     = null
}

variable "internal_ipv6_range" {
  description = "Specify the /48 range they want from the google defined ULA prefix fd20::/20"
  type        = string
  default     = null
}

variable "network_firewall_policy_enforcement_order" {
  description = "Set the order that Firewall Rules and Firewall Policies are evaluated"
  type        = string
  default     = "AFTER_CLASSIC_FIREWALL"
  validation {
    condition = contains([
      "BEFORE_CLASSIC_FIREWALL", "AFTER_CLASSIC_FIREWALL"
    ], var.network_firewall_policy_enforcement_order)
    error_message = "Valid values for \"network_firewall_policy_enforcement_order\" are: \"BEFORE_CLASSIC_FIREWALL\" | \"AFTER_CLASSIC_FIREWALL\"."
  }
}

variable "delete_default_routes_on_create" {
  description = "Default routes (0.0.0.0/0) will be deleted immediately after network creation"
  type        = bool
  default     = null
}

variable "subnets" {
  description = "A map of subnets inside the VPC. Each subnet object has a CIDR block, a region, and a boolean set to true if the subnet is public, or false if the subnet is private"
  type = map(object({
    cidr_block    = string
    region        = string
    public_access = bool
  }))
  default = {}
}

variable "gke_subnet" {
  description = "The GKE subnet. The subnet contains a name, a CIDR block for nodes, a CIDR block for Pods, a CIDR block for services, a region, and an optional boolean set to true if the subnet is public, which private nodes need to pull public images"
  type = object({
    name                = string
    nodes_cidr_block    = string
    pods_cidr_block     = string
    services_cidr_block = string
    region              = string
    public_access       = optional(bool, false)
  })
  default = null
}

variable "enable_google_access" {
  description = "Access Google APIs and services by using Private Google Access"
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "VPC flow logs on the subnets, billed by volume (generation and Cloud Logging ingestion). flow_log_max_aggregation_interval is ignored without them"
  type        = bool
  default     = true
  nullable    = false
}

variable "flow_log_max_aggregation_interval" {
  description = "The maximum interval of time during which a flow of packets is captured and aggregated into a flow log"
  type        = string
  default     = "INTERVAL_5_SEC"
  validation {
    condition     = contains(["INTERVAL_5_SEC", "INTERVAL_30_SEC", "INTERVAL_1_MIN", "INTERVAL_5_MIN", "INTERVAL_10_MIN", "INTERVAL_15_MIN"], var.flow_log_max_aggregation_interval)
    error_message = "The valid values for the maximum interval of time during which a flow of packets is captured and aggregated into a flow log: \"INTERVAL_5_SEC\" | \"INTERVAL_30_SEC\" | \"INTERVAL_1_MIN\" | \"INTERVAL_5_MIN\" | \"INTERVAL_10_MIN\" | \"INTERVAL_15_MIN\"."
  }
}

variable "service_connection_policies" {
  description = "Service connection policies, keyed by name. Each one lets a Google service of the given class (gcp-memorystore for Memorystore for Valkey for instance) create Private Service Connect endpoints in the listed subnets, which are names of \"subnets\" or of \"gke_subnet\" in a single region. A policy is unique per region and service class"
  type = map(object({
    service_class = string
    subnets       = list(string)
    limit         = optional(number)
  }))
  default  = {}
  nullable = false
}
