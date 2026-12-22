# AWS ECR pull-through caches

Pull-through caches of public container registries, so that the nodes pull from ECR in their region instead of the
internet: one rule per upstream (Quay, registry.k8s.io and public ECR by default). A pull of an image not cached yet
creates its repository, fetches it from the upstream and keeps it.

This module creates:

* One pull-through cache rule per entry of `upstreams`, on the prefix `<name>/<key>`. Docker Hub and GHCR need
  credentials, from a Secrets Manager secret the caller creates (`credential_arn`).
* A repository creation template for the repositories under `<name>/`: a lifecycle policy keeping the `keep_images`
  most recent images of each one.
* An IAM policy (`pull_policy_arn` output) to attach to the role of the nodes: `AmazonEC2ContainerRegistryReadOnly`
  does not allow the first pull of an image.

The image prefix of each upstream is in the `urls` output. An image keeps its upstream path behind it:
`quay.io/jetstack/cert-manager-controller` becomes `<urls.quay>/jetstack/cert-manager-controller`, and the official
Docker Hub images take the `library/` prefix.

> Note: ECR creates the repositories, so Terraform does not know them and `terraform destroy` leaves them, images
> included. List them with
> `aws ecr describe-repositories --query "repositories[?starts_with(repositoryName, '<name>/')].repositoryName"`, and
> delete each one with `aws ecr delete-repository --force --repository-name <repository>`. The first command also lists
> any repository created under `<name>/` by other means.

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->

## Examples

```{toctree}
:maxdepth: 2
:glob:

examples/**
```
