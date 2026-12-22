# AWS S3 Express One Zone

A directory bucket of [S3 Express One Zone](https://docs.aws.amazon.com/AmazonS3/latest/userguide/directory-buckets-overview.html)
for the object storage of ArmoniK Core: single-digit millisecond requests and no ramp-up of the request rate, against a
single availability zone and a higher storage price, which suits the short-lived payloads and results of the tasks.

This module creates:

* The bucket `<name>--<availability_zone_id>--x-s3`, encrypted with SSE-S3, or SSE-KMS with `kms_key_arn`.
* A lifecycle rule deleting the parts of the multipart uploads left unfinished.

The clients need `s3express:CreateSession` on the `arn` output: the SDK opens a session with it, then the session
authorizes the object operations. ArmoniK Core passes its `S3__EndpointUrl` to the SDK as is, so give it the
`endpoint_url` output, the zonal endpoint, rather than the regional S3 endpoint. In a VPC, a gateway endpoint
`com.amazonaws.<region>.s3express` keeps the traffic off the NAT gateway. The data lives in one zone: keep the clients
there for the lowest latency.

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->

## Examples

```{toctree}
:maxdepth: 2
:glob:

examples/**
```
