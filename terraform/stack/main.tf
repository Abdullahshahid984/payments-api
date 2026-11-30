# One root module, two environments. The only things that differ between staging
# and production are the values in env/<name>.tfvars and the state file.

data "aws_caller_identity" "current" {}

locals {
  name = "payments-${var.environment}"

  # Built from known values instead of looking the repository up. A data source would
  # also call ecr:DescribeImages, which the deploy roles do not (and need not) have.
  ecr_repository_arn = "arn:aws:ecr:${var.region}:${data.aws_caller_identity.current.account_id}:repository/${var.ecr_repository_name}"
}

module "network" {
  source = "../modules/network"

  name               = local.name
  region             = var.region
  vpc_cidr           = var.vpc_cidr
  az_count           = var.az_count
  single_nat_gateway = var.single_nat_gateway
}

module "database" {
  source = "../modules/database"

  name                = local.name
  deletion_protection = var.deletion_protection
}

module "service" {
  source = "../modules/service"

  name               = local.name
  region             = var.region
  vpc_id             = module.network.vpc_id
  public_subnet_ids  = module.network.public_subnet_ids
  private_subnet_ids = module.network.private_subnet_ids

  image_uri          = var.image_uri
  ecr_repository_arn = local.ecr_repository_arn

  table_name = module.database.table_name
  table_arn  = module.database.table_arn

  cpu           = var.cpu
  memory        = var.memory
  desired_count = var.desired_count

  domain_name     = var.domain_name
  route53_zone_id = var.route53_zone_id

  alb_deletion_protection     = var.deletion_protection
  secret_recovery_window_days = var.secret_recovery_window_days
}

module "alarms" {
  source = "../modules/alarms"

  name                    = local.name
  alb_arn_suffix          = module.service.alb_arn_suffix
  target_group_arn_suffix = module.service.target_group_arn_suffix
  table_name              = module.database.table_name
  alarm_email             = var.alarm_email
}
