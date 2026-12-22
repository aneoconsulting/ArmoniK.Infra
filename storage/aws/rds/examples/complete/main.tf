resource "aws_kms_key" "rds" {
  description             = "RDS instance rds-complete"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

module "complete_rds" {
  source         = "../.."
  name           = "rds-complete"
  engine_version = "18.4"
  instance_class = "db.m8g.xlarge"
  multi_az       = true
  storage = {
    allocated     = 100
    max_allocated = 500
  }
  vpc_id                    = var.vpc_id
  subnet_ids                = var.subnet_ids
  client_security_group_ids = var.client_security_group_ids
  kms_key_arn               = aws_kms_key.rds.arn
  parameters = {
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
  maintenance_window  = "sun:03:00-sun:04:00"
  final_snapshot      = false
  deletion_protection = false
  apply_immediately   = true
  tags = {
    example = "complete"
  }
}
