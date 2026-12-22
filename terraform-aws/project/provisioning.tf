resource "null_resource" "ansible" {

  triggers = {
    instance_id = aws_instance.web.id
    public_ip   = aws_instance.web.public_ip

    ansible_hash = sha256(jsonencode({
      for file in fileset("${path.module}/ansible", "**") :
      file => filesha256("${path.module}/ansible/${file}")
      if file != "secrets.yml"
    }))
  }

  depends_on = [
    aws_instance.web,
    local_sensitive_file.private_key,
    aws_route_table_association.public,
    aws_vpc_security_group_ingress_rule.ssh,
    aws_vpc_security_group_egress_rule.all
  ]

  provisioner "local-exec" {
    working_dir = path.module

    environment = {
      EC2_IP  = aws_instance.web.public_ip
      SSH_KEY = abspath(local_sensitive_file.private_key.filename)
    }

    command = <<-EOT
      /root/.venvs/ansible-dz4/bin/ansible-playbook \
        -i "$EC2_IP," \
        -u ubuntu \
        --private-key "$SSH_KEY" \
        ansible/playbook.yml
    EOT
  }
}
