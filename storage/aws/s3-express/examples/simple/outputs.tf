output "bucket" {
  description = "Name, ARN and zonal endpoint of the bucket."
  value = {
    name         = module.simple_s3_express.name
    arn          = module.simple_s3_express.arn
    endpoint_url = module.simple_s3_express.endpoint_url
  }
}
