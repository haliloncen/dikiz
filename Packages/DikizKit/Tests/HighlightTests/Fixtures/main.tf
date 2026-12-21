# Synthetic Terraform.
variable "region" {
  type    = string
  default = "eu-west-1"
}

resource "aws_instance" "web" {
  count         = 2
  ami           = "ami-synthetic"
  instance_type = "t3.micro"
  tags = {
    Name = "web-${count.index}"
  }
}

output "ids" {
  value = [for i in aws_instance.web : i.id]
}
