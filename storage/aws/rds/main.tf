data "aws_region" "current" {}

locals {
  region = data.aws_region.current.region
  tags   = merge(var.tags, { module = "rds" })
  major  = split(".", var.engine_version)[0]

  parameters = merge({
    # Core streams the changes of its tables through logical replication (publication armonik_pub)
    "rds.logical_replication" = "1"
    "rds.force_ssl"           = "1"
    # Up to 4 slots and walsenders per control plane pod serving GetEvents
    max_replication_slots = "50"
    max_wal_senders       = "50"
  }, var.parameters)

  client_rules = concat(
    [for id in var.client_security_group_ids : { security_group_id = id, cidr = null }],
    [for cidr in var.client_cidr_blocks : { security_group_id = null, cidr = cidr }],
  )
}

resource "aws_db_subnet_group" "rds" {
  name_prefix = "${var.name}-"
  description = "Subnets of the RDS instance ${var.name}"
  subnet_ids  = var.subnet_ids
  tags        = local.tags
}

resource "aws_security_group" "rds" {
  name_prefix = "${var.name}-rds-"
  description = "PostgreSQL of the RDS instance ${var.name}"
  vpc_id      = var.vpc_id
  tags        = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

# count, not for_each: the security groups of the clients are often created in the same apply
resource "aws_vpc_security_group_ingress_rule" "clients" {
  count                        = length(local.client_rules)
  security_group_id            = aws_security_group.rds.id
  description                  = "PostgreSQL from the clients"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = local.client_rules[count.index].security_group_id
  cidr_ipv4                    = local.client_rules[count.index].cidr
  tags                         = local.tags
}

# Parameters applied at the next reboot: the static ones (logical replication, slots) cannot be applied otherwise,
# and RDS stores rds.force_ssl as pending-reboot anyway (immediate would show as a change in every plan). The instance
# is created with this group, so they hold from the start.
resource "aws_db_parameter_group" "rds" {
  name_prefix = "${var.name}-"
  family      = "postgres${local.major}"
  description = "Parameters of the RDS instance ${var.name}"
  tags        = local.tags

  dynamic "parameter" {
    for_each = local.parameters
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

# Generated here rather than by RDS (manage_master_user_password): RDS rotates its secret, while Core reads the
# password once at startup and opens new connections with it for its whole life.
resource "random_password" "master" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "credentials" {
  name_prefix = "${var.name}-credentials-"
  description = "PostgreSQL user of ArmoniK Core on the RDS instance ${var.name}"
  kms_key_id  = var.kms_key_arn
  tags        = local.tags
}

# The default fields of the credentials of the external PostgreSQL in the charts
resource "aws_secretsmanager_secret_version" "credentials" {
  secret_id = aws_secretsmanager_secret.credentials.id
  secret_string = jsonencode({
    username = var.username
    password = random_password.master.result
  })
}

# A snapshot outlives its instance and its name is unique in the account and region: with a fixed one, the destroy of
# an instance created again under the same name would fail
resource "random_id" "final_snapshot" {
  byte_length = 4
}

resource "aws_db_instance" "rds" {
  identifier     = var.name
  engine         = "postgres"
  engine_version = var.engine_version
  # A pinned minor version would drift with the automatic upgrades
  auto_minor_version_upgrade = !strcontains(var.engine_version, ".")
  instance_class             = var.instance_class

  storage_type          = "gp3"
  allocated_storage     = var.storage.allocated
  max_allocated_storage = var.storage.max_allocated
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  db_name  = var.database
  username = var.username
  password = random_password.master.result
  port     = 5432

  multi_az               = var.multi_az
  availability_zone      = var.availability_zone
  publicly_accessible    = false
  db_subnet_group_name   = aws_db_subnet_group.rds.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  parameter_group_name   = aws_db_parameter_group.rds.name

  performance_insights_enabled          = var.performance_insights.enabled
  performance_insights_retention_period = var.performance_insights.enabled ? var.performance_insights.retention_period : null
  performance_insights_kms_key_id       = var.performance_insights.enabled ? var.kms_key_arn : null

  backup_retention_period   = var.backup.retention_period
  backup_window             = var.backup.window
  maintenance_window        = var.maintenance_window
  copy_tags_to_snapshot     = true
  skip_final_snapshot       = !var.final_snapshot
  final_snapshot_identifier = var.final_snapshot ? "${var.name}-final-${random_id.final_snapshot.hex}" : null
  deletion_protection       = var.deletion_protection
  apply_immediately         = var.apply_immediately

  tags = local.tags

  lifecycle {
    precondition {
      condition     = !var.multi_az || var.availability_zone == null
      error_message = "\"availability_zone\" cannot be set with \"multi_az\": AWS places the instance and its standby."
    }
  }
}

# Certificates that sign the server certificate of the instance
data "http" "rds_ca" {
  url = "https://truststore.pki.rds.amazonaws.com/${local.region}/${local.region}-bundle.pem"
}
