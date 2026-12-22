data "aws_region" "current" {}

data "aws_partition" "current" {}

locals {
  region = data.aws_region.current.region
  tags   = merge(var.tags, { module = "aurora" })
  major  = split(".", var.engine_version)[0]

  cluster_parameters = merge({
    # Core streams the changes of its tables through logical replication (publication armonik_pub)
    "rds.logical_replication" = "1"
    "rds.force_ssl"           = "1"
    # Up to 4 slots and walsenders per control plane pod serving GetEvents
    max_replication_slots = "50"
    max_wal_senders       = "50"
  }, var.cluster_parameters)

  # Clients of the cluster and of the proxy, the proxy itself reaching the cluster through the self rule
  client_rules = concat(
    [for id in var.client_security_group_ids : { security_group_id = id, cidr = null }],
    [for cidr in var.client_cidr_blocks : { security_group_id = null, cidr = cidr }],
  )
}

resource "aws_db_subnet_group" "aurora" {
  name_prefix = "${var.name}-"
  description = "Subnets of the Aurora cluster ${var.name}"
  subnet_ids  = var.subnet_ids
  tags        = local.tags
}

resource "aws_security_group" "aurora" {
  name_prefix = "${var.name}-aurora-"
  description = "PostgreSQL of the Aurora cluster ${var.name} and of its proxy"
  vpc_id      = var.vpc_id
  tags        = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

# count, not for_each: the security groups of the clients are often created in the same apply
resource "aws_vpc_security_group_ingress_rule" "clients" {
  count                        = length(local.client_rules)
  security_group_id            = aws_security_group.aurora.id
  description                  = "PostgreSQL from the clients"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = local.client_rules[count.index].security_group_id
  cidr_ipv4                    = local.client_rules[count.index].cidr
  tags                         = local.tags
}

# The proxy shares the security group of the cluster
resource "aws_vpc_security_group_ingress_rule" "proxy" {
  count                        = var.proxy.enabled ? 1 : 0
  security_group_id            = aws_security_group.aurora.id
  description                  = "PostgreSQL from the proxy"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.aurora.id
  tags                         = local.tags
}

resource "aws_vpc_security_group_egress_rule" "proxy" {
  count                        = var.proxy.enabled ? 1 : 0
  security_group_id            = aws_security_group.aurora.id
  description                  = "PostgreSQL from the proxy to the cluster"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.aurora.id
  tags                         = local.tags
}

# Parameters applied at the next reboot: the static ones (logical replication, slots) cannot be applied otherwise,
# and RDS stores rds.force_ssl as pending-reboot anyway (immediate would show as a change in every plan). The cluster
# is created with this group, so they hold from the start.
resource "aws_rds_cluster_parameter_group" "aurora" {
  name_prefix = "${var.name}-"
  family      = "aurora-postgresql${local.major}"
  description = "Parameters of the Aurora cluster ${var.name}"
  tags        = local.tags

  dynamic "parameter" {
    for_each = local.cluster_parameters
    content {
      name         = parameter.key
      value        = parameter.value
      apply_method = "pending-reboot"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Generated here rather than by RDS (manage_master_user_password): RDS rotates its secret every 7 days, while Core
# reads the password once at startup and opens new connections with it for its whole life.
resource "random_password" "master" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "credentials" {
  name_prefix = "${var.name}-credentials-"
  description = "PostgreSQL user of ArmoniK Core on the Aurora cluster ${var.name}"
  kms_key_id  = var.kms_key_arn
  tags        = local.tags
}

# The keys RDS Proxy reads, and the default fields of the credentials of the external PostgreSQL in the charts
resource "aws_secretsmanager_secret_version" "credentials" {
  secret_id = aws_secretsmanager_secret.credentials.id
  secret_string = jsonencode({
    username = var.username
    password = random_password.master.result
  })
}

# A snapshot outlives its cluster and its name is unique in the account and region: with a fixed one, the destroy of a
# cluster created again under the same name would fail
resource "random_id" "final_snapshot" {
  byte_length = 4
}

resource "aws_rds_cluster" "aurora" {
  cluster_identifier = var.name
  engine             = "aurora-postgresql"
  engine_mode        = "provisioned"
  engine_version     = var.engine_version
  # Standard storage is "aurora": the switch back from I/O-Optimized needs the explicit value
  storage_type = var.io_optimized ? "aurora-iopt1" : "aurora"

  database_name   = var.database
  master_username = var.username
  master_password = random_password.master.result
  port            = 5432

  db_subnet_group_name            = aws_db_subnet_group.aurora.name
  vpc_security_group_ids          = [aws_security_group.aurora.id]
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.aurora.name

  storage_encrypted = true
  kms_key_id        = var.kms_key_arn

  backup_retention_period      = var.backup.retention_period
  preferred_backup_window      = var.backup.window
  preferred_maintenance_window = var.maintenance_window
  copy_tags_to_snapshot        = true
  skip_final_snapshot          = !var.final_snapshot
  final_snapshot_identifier    = var.final_snapshot ? "${var.name}-final-${random_id.final_snapshot.hex}" : null
  deletion_protection          = var.deletion_protection
  apply_immediately            = var.apply_immediately

  dynamic "serverlessv2_scaling_configuration" {
    for_each = var.serverless == null ? [] : [var.serverless]
    content {
      min_capacity             = serverlessv2_scaling_configuration.value.min_capacity
      max_capacity             = serverlessv2_scaling_configuration.value.max_capacity
      seconds_until_auto_pause = serverlessv2_scaling_configuration.value.min_capacity == 0 ? serverlessv2_scaling_configuration.value.seconds_until_auto_pause : null
    }
  }

  tags = local.tags
}

resource "aws_rds_cluster_instance" "aurora" {
  count              = var.instances
  identifier         = "${var.name}-${count.index}"
  cluster_identifier = aws_rds_cluster.aurora.id
  engine             = aws_rds_cluster.aurora.engine
  instance_class     = var.serverless == null ? var.instance_class : "db.serverless"

  db_subnet_group_name = aws_db_subnet_group.aurora.name
  availability_zone    = length(var.availability_zones) == 0 ? null : element(var.availability_zones, count.index)
  publicly_accessible  = false
  # The version is the one of the cluster (engine_version): an automatic minor upgrade would drift from it
  auto_minor_version_upgrade = false

  performance_insights_enabled          = var.performance_insights.enabled
  performance_insights_retention_period = var.performance_insights.enabled ? var.performance_insights.retention_period : null
  performance_insights_kms_key_id       = var.performance_insights.enabled ? var.kms_key_arn : null

  apply_immediately = var.apply_immediately
  tags              = local.tags
}

# Server certificates of the cluster (RDS CA of the region) and of the proxy (ACM, Amazon Root CA)
data "http" "rds_ca" {
  url = "https://truststore.pki.rds.amazonaws.com/${local.region}/${local.region}-bundle.pem"
}

data "http" "amazon_root_ca" {
  for_each = var.proxy.enabled ? toset(["1", "2", "3", "4"]) : toset([])
  url      = "https://www.amazontrust.com/repository/AmazonRootCA${each.key}.pem"
}

# RDS Proxy: reads the credentials secret to authenticate the clients and to open its server connections
data "aws_iam_policy_document" "proxy_assume" {
  count = var.proxy.enabled ? 1 : 0
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["rds.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "proxy" {
  count = var.proxy.enabled ? 1 : 0
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.credentials.arn]
  }
  dynamic "statement" {
    for_each = var.kms_key_arn == null ? [] : [var.kms_key_arn]
    content {
      actions   = ["kms:Decrypt"]
      resources = [statement.value]
      condition {
        test     = "StringEquals"
        variable = "kms:ViaService"
        values   = ["secretsmanager.${local.region}.${data.aws_partition.current.dns_suffix}"]
      }
    }
  }
}

resource "aws_iam_role" "proxy" {
  count              = var.proxy.enabled ? 1 : 0
  name_prefix        = "${substr(var.name, 0, 25)}-proxy-"
  description        = "RDS Proxy of the Aurora cluster ${var.name}"
  assume_role_policy = data.aws_iam_policy_document.proxy_assume[0].json
  tags               = local.tags
}

resource "aws_iam_role_policy" "proxy" {
  count  = var.proxy.enabled ? 1 : 0
  name   = "secret"
  role   = aws_iam_role.proxy[0].id
  policy = data.aws_iam_policy_document.proxy[0].json
}

resource "aws_db_proxy" "aurora" {
  count                  = var.proxy.enabled ? 1 : 0
  name                   = var.name
  engine_family          = "POSTGRESQL"
  role_arn               = aws_iam_role.proxy[0].arn
  vpc_subnet_ids         = var.subnet_ids
  vpc_security_group_ids = [aws_security_group.aurora.id]
  require_tls            = true
  idle_client_timeout    = var.proxy.idle_client_timeout
  debug_logging          = var.proxy.debug_logging

  auth {
    auth_scheme               = "SECRETS"
    secret_arn                = aws_secretsmanager_secret.credentials.arn
    iam_auth                  = "DISABLED"
    client_password_auth_type = "POSTGRES_SCRAM_SHA_256"
    description               = "PostgreSQL user of ArmoniK Core"
  }

  tags = local.tags

  # The role reads the secret from the start
  depends_on = [aws_iam_role_policy.proxy, aws_secretsmanager_secret_version.credentials]
}

resource "aws_db_proxy_default_target_group" "aurora" {
  count         = var.proxy.enabled ? 1 : 0
  db_proxy_name = aws_db_proxy.aurora[0].name

  connection_pool_config {
    max_connections_percent      = var.proxy.max_connections_percent
    max_idle_connections_percent = var.proxy.max_idle_connections_percent
    connection_borrow_timeout    = var.proxy.connection_borrow_timeout
    session_pinning_filters      = var.proxy.session_pinning_filters
  }
}

resource "aws_db_proxy_target" "aurora" {
  count                 = var.proxy.enabled ? 1 : 0
  db_proxy_name         = aws_db_proxy.aurora[0].name
  target_group_name     = aws_db_proxy_default_target_group.aurora[0].name
  db_cluster_identifier = aws_rds_cluster.aurora.id
  # The proxy registers the instances of the cluster as they come
  depends_on = [aws_rds_cluster_instance.aurora]
}
