# ArmoniK on AWS managed services

`charts/armonik/values-aws.yaml` deploys ArmoniK on Amazon EKS with its state in AWS managed services
instead of in-cluster stores:

| Role | AWS service | Replaces | Values |
| --- | --- | --- | --- |
| Tables | Aurora or RDS PostgreSQL | MongoDB | `dependencies.externalPostgresql` |
| Objects | S3 | Redis (valkey) | `dependencies.s3` |
| Queues | SQS | ActiveMQ | `dependencies.sqs` |
| Logs | CloudWatch Logs | Seq | `dependencies.fluent-bit.config.outputs` |
| AWS credentials | EKS Pod Identity | static keys | none: associations on the AWS side |

Grafana and the Prometheus stack stay in the cluster; KEDA scales the partitions from the control-plane
metrics-exporter, so neither sits on the scaling path.

The table storage needs an ArmoniK Core release that ships the PostgreSQL adapter
(ArmoniK.Core#1302).

## Prerequisites

- An EKS cluster, Kubernetes 1.29 or later, with the `eks-pod-identity-agent` add-on.
- The AWS resources below, created by the Terraform modules of this repository or by your own
  tooling: the charts create none of them.
- The operators release (`charts/armonik-operators`), installed first.

## AWS resources

| Resource | Notes |
| --- | --- |
| Aurora PostgreSQL cluster (or an RDS PostgreSQL instance) | Reachable from the nodes on 5432, TLS on. Note the writer endpoint and the database name. |
| S3 bucket | One per ArmoniK deployment. |
| IAM role `armonik-core` | Bound to the control-plane and compute-plane ServiceAccounts. |
| IAM role `armonik-fluent-bit` | Bound to the fluent-bit ServiceAccount. |
| Pod Identity associations | One per ServiceAccount, see [Pod Identity](#pod-identity). |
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

## Pod Identity

The charts set no role: the EKS Pod Identity agent hands each pod the credentials of the role
associated with its ServiceAccount, which the AWS SDKs of Core and fluent-bit (5.2 or later) pick up
on their own. Both roles trust the Pod Identity service:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Service": "pods.eks.amazonaws.com" },
      "Action": ["sts:AssumeRole", "sts:TagSession"]
    }
  ]
}
```

An association names a namespace and a ServiceAccount. Those names derive from the release name:

| ServiceAccount | Role |
| --- | --- |
| `<release>-control-plane` | `armonik-core` |
| `<release>-compute-plane` | `armonik-core` |
| `<release>-fluent-bit` | `armonik-fluent-bit` |

A compute plane installed as its own release (`charts/armonik-compute-plane`) uses the ServiceAccount
of the umbrella's compute plane by default; one that creates its own needs its own association.

```sh
aws eks create-pod-identity-association --cluster-name <cluster> --namespace armonik \
  --service-account armonik-control-plane --role-arn arn:aws:iam::111122223333:role/armonik-core
```

or, in Terraform:

```hcl
resource "aws_eks_pod_identity_association" "armonik_control_plane" {
  cluster_name    = var.cluster_name
  namespace       = "armonik"
  service_account = "armonik-control-plane"
  role_arn        = aws_iam_role.armonik_core.arn
}
```

and likewise for `armonik-compute-plane` and `armonik-fluent-bit` with a release named `armonik`. A pod
picks its credentials up at start, so create the associations before the install, or restart the pods
afterwards.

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
Prometheus URL (the `armonik-operators` NOTES print it), the database endpoint, the bucket,
the region (also in the fluent-bit output) and the queue prefix. `values-aws.yaml` disables Seq; the
umbrella refuses to render with Seq disabled while a fluent-bit output still ships to it.

## Limitations

- The compute-plane fluent-bit sidecar mode (`fluentBit.isDaemonSet: false`) keeps its own
  configuration and does not ship to CloudWatch.
- The images still come from their public registries; relocating them to Amazon ECR is a separate step.
- Fargate is not covered: fluent-bit and node-exporter run as DaemonSets.
