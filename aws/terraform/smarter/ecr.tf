#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:       Dec-2026
#
# usage:      Until December 2026, each environment had an ECR repository of
#             its own (smarter-ubc-prod, smarter-ubc-alpha, smarter-local),
#             which smarter's Build workflow pushed that environment's image
#             to. Now Build pushes one image, to Docker Hub, and every
#             installation's cluster pulls it through its ECR pull-through
#             cache (the kubernetes stack). These blocks take the repositories
#             out of the state without deleting them: a repository that holds
#             images can't be destroyed. Delete them by hand, once nothing
#             deploys from them:
#               aws ecr delete-repository --force --repository-name <name>
#------------------------------------------------------------------------------

removed {
  from = aws_ecr_lifecycle_policy.smarter

  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_ecr_repository.smarter

  lifecycle {
    destroy = false
  }
}
