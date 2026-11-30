environment        = "production"
region             = "us-east-1"
vpc_cidr           = "10.20.0.0/16"
az_count           = 2
single_nat_gateway = false # NAT per AZ, so losing one AZ does not cut off outbound traffic
desired_count      = 2     # one task per AZ
cpu                = 256
memory             = 512
# In a real account set these so the ALB gets a real ACM certificate:
# domain_name     = "api.example.com"
# route53_zone_id = "Z0123456789ABC"
# alarm_email     = "oncall@example.com"
