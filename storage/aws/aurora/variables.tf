variable "name" {
  description = "Identifier of the Aurora cluster, also the prefix of its instances (<name>-<index>), parameter group, security group, secret and proxy: lowercase letters, digits or hyphens, starting with a letter."
  type        = string
  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,56}[a-z0-9])?$", var.name)) && !strcontains(var.name, "--")
    error_message = "\"name\" must be up to 58 lowercase letters, digits or hyphens, start with a letter, not end with a hyphen and not hold two hyphens in a row."
  }
}

variable "engine_version" {
  description = "Aurora PostgreSQL version, <major>.<minor>. ArmoniK Core needs PostgreSQL 18 or later. The instances do not upgrade their minor version on their own: change it here."
  type        = string
  default     = "18.4"
  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+$", var.engine_version))
    error_message = "\"engine_version\" must be <major>.<minor>, such as 18.4."
  }
}

variable "instance_class" {
  description = "Class of the instances of the cluster, such as db.r8g.large (2 vCPUs) or db.r8g.4xlarge (16 vCPUs). Ignored when serverless is set."
  type        = string
  default     = "db.r8g.large"
}

variable "instances" {
  description = "Number of instances: the writer, which Core uses, then readers in other zones that take over on a failure."
  type        = number
  default     = 1
  nullable    = false
  validation {
    condition     = var.instances >= 1 && floor(var.instances) == var.instances
    error_message = "\"instances\" must be an integer of at least 1."
  }
}

variable "serverless" {
  description = <<-EOT
    Aurora Serverless v2 instances (db.serverless) instead of instance_class: the capacity of each instance follows the
    load between min_capacity and max_capacity, in ACUs (1 ACU: about 2 GiB of memory with the matching CPU), by steps
    of 0.5. max_connections derives from max_capacity. Null keeps provisioned instances.
    See https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-serverless-v2.html.
    * min_capacity: floor, from 0 to 256. 0 lets an idle instance pause, which never happens while Core holds
      connections or logical replication slots.
    * max_capacity: ceiling, from 1 to 256.
    * seconds_until_auto_pause: idle seconds before a pause when min_capacity is 0, from 300 to 86400.
  EOT
  type = object({
    min_capacity             = optional(number, 0.5)
    max_capacity             = number
    seconds_until_auto_pause = optional(number)
  })
  default = null
  validation {
    condition = var.serverless == null || (
      var.serverless.min_capacity >= 0 && var.serverless.max_capacity >= 1 && var.serverless.max_capacity <= 256 &&
      var.serverless.min_capacity <= var.serverless.max_capacity &&
      floor(var.serverless.min_capacity * 2) == var.serverless.min_capacity * 2 &&
      floor(var.serverless.max_capacity * 2) == var.serverless.max_capacity * 2
    )
    error_message = "\"serverless\" capacities must be multiples of 0.5, with 0 <= min_capacity <= max_capacity, 1 <= max_capacity <= 256."
  }
}

variable "io_optimized" {
  description = "Aurora I/O-Optimized storage (aurora-iopt1): no charge per I/O, higher instance and storage prices; worth it when the I/O are more than about a quarter of the bill. AWS limits how often a cluster switches to it (IOOptimizedNextAllowedModificationTime in describe-db-clusters)."
  type        = bool
  default     = false
  nullable    = false
}

variable "vpc_id" {
  description = "VPC of the cluster and of its clients."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets of the cluster and of the proxy, in at least two availability zones."
  type        = list(string)
  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "\"subnet_ids\" must hold subnets of at least two availability zones."
  }
}

variable "availability_zones" {
  description = "Zones of the instances, in order and starting over when there are fewer zones than instances, such as [\"eu-west-3a\"] to keep a single instance in the zone of its clients. Each one needs a subnet in subnet_ids. Empty lets AWS choose. Changing the zone of an instance recreates it, not the data."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "client_security_group_ids" {
  description = "Security groups allowed to connect to the cluster and to the proxy on 5432, such as the one of the EKS nodes (pods of the VPC CNI share it)."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "client_cidr_blocks" {
  description = "IPv4 ranges allowed to connect to the cluster and to the proxy on 5432."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "kms_key_arn" {
  description = "KMS key encrypting the storage, the Performance Insights data and the credentials secret. Null uses the AWS managed keys."
  type        = string
  default     = null
}

variable "database" {
  description = "Name of the database of ArmoniK Core."
  type        = string
  default     = "armonik"
}

variable "username" {
  description = "Master user of the cluster, used by ArmoniK Core: rds_superuser, so it can create the publication and the logical replication slots of Core. Its password is generated by the module and kept in a Secrets Manager secret (secret_arn output), never rotated behind the running Core processes."
  type        = string
  default     = "armonik"
}

variable "cluster_parameters" {
  description = "PostgreSQL parameters of the cluster parameter group, merged over the defaults of the module: rds.logical_replication = 1 (Core streams the changes of its tables through logical replication), rds.force_ssl = 1, and max_replication_slots = max_wal_senders = 50 (up to 4 per control plane pod serving GetEvents). Applied at the next reboot once the cluster exists (pending-reboot). See https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/AuroraPostgreSQL.Reference.ParameterGroups.html."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "performance_insights" {
  description = <<-EOT
    Performance Insights on the instances: wait events and top statements.
    * enabled: collect them.
    * retention_period: days kept, 7 (free) or a multiple of 31 up to 731.
  EOT
  type = object({
    enabled          = optional(bool, true)
    retention_period = optional(number, 7)
  })
  default  = {}
  nullable = false
}

variable "backup" {
  description = <<-EOT
    Automated backups, continuous within the retention period.
    * retention_period: days, from 1 to 35.
    * window: daily backup window, hh24:mi-hh24:mi in UTC, null lets AWS choose.
  EOT
  type = object({
    retention_period = optional(number, 7)
    window           = optional(string)
  })
  default  = {}
  nullable = false
}

variable "maintenance_window" {
  description = "Weekly maintenance window, ddd:hh24:mi-ddd:hh24:mi in UTC (such as sun:02:00-sun:03:00). Null lets AWS choose."
  type        = string
  default     = null
}

variable "final_snapshot" {
  description = "Take a snapshot named <name>-final-<random suffix> when the cluster is destroyed."
  type        = bool
  default     = true
  nullable    = false
}

variable "deletion_protection" {
  description = "Block the deletion of the cluster through the API, Terraform included."
  type        = bool
  default     = true
  nullable    = false
}

variable "apply_immediately" {
  description = "Apply the changes of the cluster and of its instances right away instead of in the next maintenance window. Parameter group changes still wait for a reboot."
  type        = bool
  default     = false
  nullable    = false
}

variable "proxy" {
  description = <<-EOT
    RDS Proxy in front of the writer: a pool of server connections shared by the clients, on its own endpoint
    (pooler_host output). It does not relay logical replication: the GetEvents streams of Core stay on the cluster
    endpoint (host output). See https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-proxy.html.
    * enabled: create the proxy.
    * max_connections_percent: share of max_connections of the writer the proxy opens at most.
    * max_idle_connections_percent: share of max_connections the proxy keeps open while idle.
    * connection_borrow_timeout: seconds a client waits for a server connection before an error.
    * idle_client_timeout: seconds before the proxy closes an idle client connection.
    * session_pinning_filters: statements that do not pin a client to a server connection, EXCLUDE_VARIABLE_SETS.
    * debug_logging: log the SQL statements, for troubleshooting only.
  EOT
  type = object({
    enabled                      = optional(bool, false)
    max_connections_percent      = optional(number, 100)
    max_idle_connections_percent = optional(number, 50)
    connection_borrow_timeout    = optional(number, 120)
    idle_client_timeout          = optional(number, 1800)
    session_pinning_filters      = optional(list(string), [])
    debug_logging                = optional(bool, false)
  })
  default  = {}
  nullable = false
}

variable "tags" {
  description = "Tags of the resources."
  type        = map(string)
  default     = {}
  nullable    = false
}
