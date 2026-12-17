#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:       July-2023
#
# usage:      Smarter app infrastructure - create Kubernetes secrets for the
#             Smarter app. These include:
#             - MySQL root credentials
#             - MySQL credentials for the Smarter app
#             - Admin credentials for the Smarter app
#             - Django secret key for the Smarter app
#             - Fernet key that encrypts the Smarter app's Secrets
#             - Fernet keys that encrypt the tool workers' tool calls in Redis
#             - Redis password for the Smarter app
#             - Redis ACL users' passwords (the tool worker's and the Extension worker's)
#------------------------------------------------------------------------------

#--------------------------------------------------------------
# Deploy containerized application to an existing Kubernetes cluster
#--------------------------------------------------------------

# resource "kubernetes_manifest" "deployment" {
#   manifest = yamldecode(data.template_file.deployment.rendered)
# }

# 3. horizontal scaling policy
# 4. vertical scaling policy
# 9. mysql secret
resource "random_password" "mysql_root" {
  length           = 16
  special          = true
  override_special = "_%@"
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "mysql_root" {
  metadata {
    name      = "mysql-root"
    namespace = local.environment_namespace
  }

  data = {
    MYSQL_ROOT_USERNAME = var.mysql_root_username
    MYSQL_ROOT_PASSWORD = var.mysql_root_password
    MYSQL_HOST          = var.mysql_host
    MYSQL_PORT          = var.mysql_port
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}



resource "random_password" "mysql_smarter" {
  length           = 16
  special          = true
  override_special = "_%@"
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "mysql_smarter" {
  metadata {
    name      = "mysql-smarter"
    namespace = local.environment_namespace
  }

  data = {
    SMARTER_MYSQL_DATABASE = local.mysql_database
    SMARTER_MYSQL_USERNAME = local.mysql_username
    SMARTER_MYSQL_PASSWORD = random_password.mysql_smarter.result
    MYSQL_HOST             = var.mysql_host
    MYSQL_PORT             = var.mysql_port
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

resource "random_password" "smarter_admin_password" {
  length           = 16
  special          = true
  override_special = "_%@"
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "smarter_admin_password" {
  metadata {
    name      = "smarter-admin"
    namespace = local.environment_namespace
  }

  data = {
    SMARTER_ADMIN_USERNAME = "admin"
    SMARTER_ADMIN_PASSWORD = random_password.smarter_admin_password.result
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}


resource "random_password" "django_secret_key" {
  length           = 16
  special          = true
  override_special = "_%@"
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "django_secret_key" {
  metadata {
    name      = "smarter-django-secret-key"
    namespace = local.environment_namespace
  }

  data = {
    SECRET_KEY = random_password.django_secret_key.result
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

# The Fernet key that encrypts this environment's Smarter Secrets (the LLM
# providers' API keys, and every Secret that users save) in its database. The
# Smarter Helm chart reads it from this Secret (infrastructureSecrets) as
# SMARTER_PLATFORM_FERNET_ENCRYPTION_KEY, and gives it only to the pods that
# decrypt Secrets (files/credentials.json). A Fernet key is 32 random bytes in
# URL-safe base64.
#
# The key is as precious as the database: without it, a database or its backup
# can't decrypt a single Smarter Secret. So:
# - prevent_destroy stops any plan that would replace it. Changing length, or
#   anything else that forces a new key, is never a routine change.
# - Back up the Terraform state: it holds the key, as it holds the Django key.
# - An environment that already has a key, made before this resource existed,
#   must import it before its first apply, or apply generates a new one:
#     terragrunt import 'random_bytes.fernet_encryption_key[0]' '<key in standard base64>'
#   Its standard base64 is the URL-safe key with - and _ turned back into + and /.
# The local environment's key is in its docker-compose .env, so it has none here.
resource "random_bytes" "fernet_encryption_key" {
  count  = local.is_local_environment ? 0 : 1
  length = 32

  lifecycle {
    prevent_destroy = true
  }
}

resource "kubernetes_secret_v1" "fernet_encryption_key" {
  count = local.is_local_environment ? 0 : 1

  metadata {
    name      = "smarter-fernet-encryption-key"
    namespace = local.environment_namespace
  }

  data = {
    FERNET_ENCRYPTION_KEY = replace(replace(random_bytes.fernet_encryption_key[0].base64, "+", "-"), "/", "_")
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

# Two Fernet keys that encrypt tool calls while they wait in Redis (smarter
# issue #1293).
#
# The platform sends tool calls to two workers through Redis: the tool worker
# and the Extension worker. A tool call includes the credentials it needs, so
# Smarter encrypts each call before queuing it, and the worker encrypts the
# result it sends back. Each worker has its own key, so neither worker can read
# the other's calls.
#
# The Smarter Helm chart reads these Secrets (infrastructureSecrets) and gives
# each key only to the pods that need it (files/credentials.json).
#
# These keys don't protect stored data. A call stays in Redis for a few
# seconds, so replacing a key only fails the calls that are in Redis at that
# moment. To rotate a key without losing any calls, put the new key first in
# the setting, followed by a comma and the old key.
#
# The local environment has no Secrets here: its keys are in docker-compose's .env.
resource "random_bytes" "tool_call_encryption_key" {
  count  = local.is_local_environment ? 0 : 1
  length = 32
}

resource "kubernetes_secret_v1" "tool_call_encryption_keys" {
  count = local.is_local_environment ? 0 : 1

  metadata {
    name      = "smarter-tool-call-encryption-keys"
    namespace = local.environment_namespace
  }

  data = {
    TOOL_CALL_ENCRYPTION_KEYS = replace(replace(random_bytes.tool_call_encryption_key[0].base64, "+", "-"), "/", "_")
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

resource "random_bytes" "extension_call_encryption_key" {
  count  = local.is_local_environment ? 0 : 1
  length = 32
}

resource "kubernetes_secret_v1" "extension_call_encryption_keys" {
  count = local.is_local_environment ? 0 : 1

  metadata {
    name      = "smarter-extension-call-encryption-keys"
    namespace = local.environment_namespace
  }

  data = {
    EXTENSION_CALL_ENCRYPTION_KEYS = replace(replace(random_bytes.extension_call_encryption_key[0].base64, "+", "-"), "/", "_")
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

# The password of the environment's Redis: the Celery broker, the cache and the sessions.
# The Smarter Helm chart reads it twice from this Secret (infrastructureSecrets): its Redis
# subchart sets it as Redis's password (auth.existingSecret), and the platform's pods build
# their Redis urls from it (SMARTER_SUBSYSTEM_REDIS_PASSWORD). Until this Secret existed, the
# password was the chart's public default, "smarter" (smarter ADR-030, rule 5).
#
# Letters and digits only: the pods put it in a redis:// url, where % and @ would break the
# url's parsing. It is longer than the passwords above to make up for that.
#
# The Secret isn't named smarter-redis: the Redis subchart's fullnameOverride is
# smarter-redis, and Bitnami's chart creates a Secret of that name when it isn't given one.
resource "random_password" "redis" {
  length  = 32
  special = false
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "redis" {
  metadata {
    name      = "smarter-redis-password"
    namespace = local.environment_namespace
  }

  data = {
    REDIS_PASSWORD = random_password.redis.result
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

# The passwords of the environment's Redis ACL users, other than the default user: tools, the
# tool worker's (smarter ADR-030, rule 8), and extensions, the Extension worker's (smarter issue
# #1077), which runs Extensions' code apart from the tool worker, and can't read its queue. The Smarter Helm chart's Redis subchart reads
# this Secret (auth.acl.userSecret), whose keys must be the usernames, and so does the tool
# worker's environment (smarter.toolsEnv). The user's ACL lets it touch only its own queue, its
# results and a few cache keys, so code that the tool worker runs, an Extension's included, can't
# push a task to the infrastructure worker or read the sessions, as the default user could.
#
# Letters and digits only, for the same reason as the Redis password above.
resource "random_password" "redis_tools" {
  length  = 32
  special = false
  keepers = {
    version = "1"
  }
}

resource "random_password" "redis_extensions" {
  length  = 32
  special = false
  keepers = {
    version = "1"
  }
}

# keda, the KEDA operator's (smarter issue #1097), which may only read the length of the Celery
# queues (LLEN), to scale the workers on their backlog. Its password is also in a Secret of its own,
# smarter-redis-keda, the only Secret that the KEDA operator may read (keda.tf).
resource "random_password" "redis_keda" {
  length  = 32
  special = false
  keepers = {
    version = "1"
  }
}

resource "kubernetes_secret_v1" "redis_users" {
  metadata {
    name      = "smarter-redis-users"
    namespace = local.environment_namespace
  }

  data = {
    tools      = random_password.redis_tools.result
    extensions = random_password.redis_extensions.result
    keda       = random_password.redis_keda.result
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}

# The KEDA operator's Redis password alone, which the smarter Helm chart's TriggerAuthentication
# names. KEDA's operator may read Secrets of this name only (keda.tf, namesAllowList), so it can't
# read smarter-redis-users, whose other keys are the tool and Extension workers' passwords.
resource "kubernetes_secret_v1" "redis_keda" {
  metadata {
    name      = "smarter-redis-keda"
    namespace = local.environment_namespace
  }

  # both keys, because a KEDA TriggerAuthentication reads each parameter from a Secret
  data = {
    username = "keda"
    password = random_password.redis_keda.result
  }

  depends_on = [kubernetes_namespace_v1.smarter]
}
