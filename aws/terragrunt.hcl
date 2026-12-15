locals {
  global_vars      = read_terragrunt_config(find_in_parent_folders("global.hcl"))

  aws_region      = local.global_vars.locals.aws_region
  aws_account_id  = local.global_vars.locals.aws_account_id

  # FIX NOTE: platform_name is unnecessarily being recast here as the customer name
  # whereas the intention is for platform_name to equal 'smarter'
  platform_name   = local.global_vars.locals.shared_resource_identifier

  # The key of the stack's Terraform state: its folder, less its region's
  # state_key_prefix, or the key that its region's state_key_renames gives that
  # folder. ca-central-1's stacks keep the keys they had before they moved under
  # aws/regions/ (stack/vpc, environments/prod, ...).
  state_path = trimprefix(path_relative_to_include(), local.global_vars.locals.state_key_prefix)
  state_key  = lookup(local.global_vars.locals.state_key_renames, local.state_path, local.state_path)
}

# Generate an AWS provider block
generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<EOF
provider "aws" {
  region = "${local.aws_region}"

  # Only these AWS Account IDs may be operated on by this template
  allowed_account_ids = ["${local.aws_account_id}"]
}
EOF
}

# Configure Terragrunt to automatically store tfstate files in an S3 bucket
remote_state {
  backend = "s3"
  config = {
    encrypt        = false
    bucket         = local.global_vars.locals.state_bucket
    key            = "${local.state_key}/terraform.tfstate"
    region         = local.aws_region
    s3_bucket_tags = {
      Terraform       = "true"
      Smarter         = "true"
      UBC             = "true"
      Platform        = local.platform_name
      Platform-Region = local.aws_region
    }
    dynamodb_table_tags = {
      owner           = "terragrunt"
      name            = "Terraform lock table"
      Smarter         = "true"
      UBC             = "true"
      Platform        = local.platform_name
      Platform_Region = local.aws_region
    }
  }
  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }
}


# ---------------------------------------------------------------------------------------------------------------------
# GLOBAL PARAMETERS
# These variables apply to all configurations in this subfolder. These are automatically merged into the child
# `terragrunt.hcl` config via the include block.
# ---------------------------------------------------------------------------------------------------------------------

# Configure root level variables that all resources can inherit. This is especially helpful with multi-account configs
# where terraform_remote_state data sources are placed directly into the modules.
inputs = merge(
  local.global_vars.locals,
)
