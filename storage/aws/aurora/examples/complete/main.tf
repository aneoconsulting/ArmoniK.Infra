resource "aws_kms_key" "aurora" {
  description             = "Aurora cluster aurora-complete"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

module "complete_aurora" {
  source                    = "../.."
  name                      = "aurora-complete"
  engine_version            = "18.4"
  instance_class            = "db.r8g.xlarge"
  instances                 = 2
  io_optimized              = true
  vpc_id                    = var.vpc_id
  subnet_ids                = var.subnet_ids
  availability_zones        = var.availability_zones
  client_security_group_ids = var.client_security_group_ids
  kms_key_arn               = aws_kms_key.aurora.arn
  cluster_parameters = {
    # Planning time per statement in pg_stat_statements
    "pg_stat_statements.track_planning" = "1"
  }
  performance_insights = {
    retention_period = 31
  }
  backup = {
    retention_period = 3
    window           = "01:00-02:00"
  }
  maintenance_window = "sun:03:00-sun:04:00"
  proxy = {
    enabled                   = true
    max_connections_percent   = 90
    connection_borrow_timeout = 30
  }
  final_snapshot      = false
  deletion_protection = false
  apply_immediately   = true
  tags = {
    example = "complete"
  }
}
