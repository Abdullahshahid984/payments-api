environment        = "staging"
region             = "us-east-1"
vpc_cidr           = "10.10.0.0/16"
az_count           = 2
single_nat_gateway = true # one NAT is enough for staging, saves about $37 a month
desired_count      = 1
cpu                = 256
memory             = 512
# domain_name / route53_zone_id left unset: staging uses the self-signed demo certificate.
