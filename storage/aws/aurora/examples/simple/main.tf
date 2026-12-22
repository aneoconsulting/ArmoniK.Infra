module "simple_aurora" {
  source              = "../.."
  name                = "aurora-simple"
  vpc_id              = var.vpc_id
  subnet_ids          = var.subnet_ids
  client_cidr_blocks  = var.client_cidr_blocks
  final_snapshot      = false
  deletion_protection = false
}
