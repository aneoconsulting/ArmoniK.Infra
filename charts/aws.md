# ArmoniK on AWS managed services

`charts/armonik/values-aws.yaml` deploys ArmoniK on Amazon EKS with its state in AWS managed services
instead of in-cluster stores:

| Role | AWS service | Replaces | Values |
| --- | --- | --- | --- |
| Tables | Aurora or RDS PostgreSQL | MongoDB | `dependencies.externalPostgresql` |
| Objects | S3 | Redis (valkey) | `dependencies.s3` |
| Queues | SQS | ActiveMQ | `dependencies.sqs` |
| Logs | CloudWatch Logs | Seq | `dependencies.fluent-bit.config.outputs` |
| AWS credentials | IAM roles for service accounts (or EKS Pod Identity) | static keys | `*.serviceAccount.annotations` |

Grafana and the Prometheus stack stay in the cluster; KEDA scales the partitions from the control-plane
metrics-exporter, so neither sits on the scaling path.

The table storage needs an ArmoniK Core release that ships the PostgreSQL adapter
(ArmoniK.Core#1302).

## Prerequisites

- An EKS cluster, Kubernetes 1.29 or later, with an IAM OIDC provider (for IRSA) or the EKS Pod
  Identity agent.
- The AWS resources below, created by the Terraform modules of this repository or by your own
  tooling: the charts create none of them.
- The operators release (`charts/armonik-operators`), installed first.

## AWS resources

| Resource | Notes |
| --- | --- |
| Aurora PostgreSQL cluster (or an RDS PostgreSQL instance) | Reachable from the nodes on 5432, TLS on. Note the writer endpoint and the database name. |
| S3 bucket | One per ArmoniK deployment. |
| IAM role `armonik-core` | Assumed by the control-plane and compute-plane ServiceAccounts. |
| IAM role `armonik-fluent-bit` | Assumed by the fluent-bit ServiceAccount. |
| KMS key (optional) | For SQS server-side encryption, through `dependencies.sqs.kmsKeyId`. |

SQS queues are not pre-created: Core creates them under `dependencies.sqs.prefix`, hence
`sqs:CreateQueue` below.

### IAM policies

The policies below mirror the ones the Terraform modules of this repository attach
(`storage/aws/s3/main.tf`, `storage/aws/sqs/main.tf`), scoped to the bucket and the queue prefix.

`armonik-core` (replace the region, account, bucket and prefix):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:ListBucket", "s3:ListBucketMultipartUploads"],
      "Resource": "arn:aws:s3:::armonik-objects"
    },
    {
      "Effect": "Allow",
      "Action": [
        "s3:PutObject", "s3:GetObject", "s3:DeleteObject", "s3:AbortMultipartUpload",
        "s3:ListMultipartUploadParts"
      ],
      "Resource": "arn:aws:s3:::armonik-objects/*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "sqs:CreateQueue", "sqs:DeleteQueue", "sqs:ListQueues", "sqs:GetQueueAttributes",
        "sqs:PurgeQueue", "sqs:GetQueueUrl", "sqs:ReceiveMessage", "sqs:SendMessage",
        "sqs:DeleteMessage", "sqs:ChangeMessageVisibility"
      ],
      "Resource": "arn:aws:sqs:eu-west-3:111122223333:armonik-*"
    }
  ]
}
```

With a KMS key, add `kms:GenerateDataKey` and `kms:Decrypt` on it.

`armonik-fluent-bit`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents",
        "logs:DescribeLogStreams", "logs:PutRetentionPolicy"
      ],
      "Resource": "arn:aws:logs:eu-west-3:111122223333:log-group:/armonik/*"
    }
  ]
}
```

With IRSA, each role trusts the cluster's OIDC provider for its ServiceAccount: the umbrella names
them `<release>-control-plane`, `<release>-compute-plane` and `<release>-fluent-bit`. With EKS Pod Identity,
delete the `eks.amazonaws.com/role-arn` annotations from the values and create one Pod Identity
association per ServiceAccount instead.

## Secrets

The database credentials and the RDS CA reach Core through External Secrets, from Secrets in the
release namespace:

```sh
kubectl create secret generic armonik-postgresql -n armonik \
  --from-literal=username=<user> --from-literal=password=<password>

curl -fsSLo ca.crt https://truststore.pki.rds.amazonaws.com/eu-west-3/eu-west-3-bundle.pem
kubectl create secret generic armonik-postgresql-ca -n armonik --from-file=ca.crt
```

When RDS manages the master password in Secrets Manager, read that secret directly instead: create an
External Secrets `ClusterSecretStore` of the AWS Secrets Manager provider, then set
`dependencies.externalPostgresql.credentials.storeName` (and `storeKind: ClusterSecretStore`) to it and
`credentials.secret` to the secret's name or ARN. Its `username` and `password` keys match the
defaults.

## Install

```sh
helm install armonik-operators <armonik-operators chart> -n armonik-operators --create-namespace \
  -f operators-values.yaml

helm install armonik <armonik chart> -n armonik --create-namespace \
  -f values-aws.yaml -f my-values.yaml
```

with `operators-values.yaml` dropping the database operators this profile does not use:

```yaml
global:
  armonik:
    operators:
      mongodbOperator:
        deploy: false
      postgresqlOperator:
        deploy: false
```

`my-values.yaml` overrides every value marked `yours` in `values-aws.yaml`: the operators' namespace and
Prometheus URL (the `armonik-operators` NOTES print it), the role ARNs, the database endpoint, the bucket,
the region (also in the fluent-bit output) and the queue prefix. `values-aws.yaml` disables Seq; the
umbrella refuses to render with Seq disabled while a fluent-bit output still ships to it.

## Limitations

- The compute-plane fluent-bit sidecar mode (`fluentBit.isDaemonSet: false`) keeps its own
  configuration and does not ship to CloudWatch.
- The images still come from their public registries; relocating them to Amazon ECR is a separate step.
- Fargate is not covered: fluent-bit and node-exporter run as DaemonSets.
