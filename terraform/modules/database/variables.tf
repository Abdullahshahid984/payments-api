variable "name" {
  type = string
}

variable "deletion_protection" {
  description = "Keep true everywhere. Only set false for a deliberate teardown."
  type        = bool
  default     = true
}
