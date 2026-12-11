# TODO 6: outputs
#   url        = http://<public ip of the server>/
#   subnet_ids = the ids of the two public subnets
output "url" {
  value = "http://${aws_instance.clippy.public_ip}/"
}

output "subnet_ids" {
  value = aws_subnet.public[*].id
}