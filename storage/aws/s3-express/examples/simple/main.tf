module "simple_s3_express" {
  source               = "../.."
  name                 = "armonik-simple"
  availability_zone_id = var.availability_zone_id
  force_destroy        = true
}
