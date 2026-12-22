output "name" {
  description = "Name of the directory bucket."
  value       = aws_s3_directory_bucket.this.bucket
}

output "arn" {
  description = "ARN of the bucket (arn:aws:s3express:...), the resource of s3express:CreateSession: a client calls it once per session, then the session authorizes the object operations."
  value       = aws_s3_directory_bucket.this.arn
}

output "availability_zone_id" {
  description = "Availability Zone ID of the bucket."
  value       = var.availability_zone_id
}

output "endpoint_url" {
  description = "Zonal endpoint of the bucket, for a client that takes an explicit endpoint, such as ArmoniK Core (S3__EndpointUrl): the SDK reaches https://<bucket>.<endpoint host>. The VPC gateway endpoint com.amazonaws.<region>.s3express keeps the traffic in the VPC."
  value       = "https://s3express-${var.availability_zone_id}.${data.aws_region.current.region}.amazonaws.com"
}
