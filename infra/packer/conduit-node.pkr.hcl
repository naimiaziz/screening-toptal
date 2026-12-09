# Bakes the immutable "conduit-node" AMI:
#   Amazon Linux 2023  +  Ansible roles (hardening, Node 22, CloudWatch agent,
#   the compiled API release, ops/backup tooling)  ->  AMI tagged with the git SHA.
#
# One image serves both Auto Scaling groups; role is selected at first boot.
#
#   packer init  infra/packer
#   packer build -var subnet_id=subnet-xxxx -var release_sha=$(git rev-parse HEAD) \
#                -var release_tarball=dist/conduit-api-$(git rev-parse HEAD).tar.gz infra/packer

packer {
  required_version = ">= 1.11.0"
  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = ">= 1.3.0"
    }
    ansible = {
      source  = "github.com/hashicorp/ansible"
      version = ">= 1.1.0"
    }
  }
}

variable "region" {
  type    = string
  default = "eu-north-1"
}

variable "subnet_id" {
  description = "Public subnet created by infra/terraform/bootstrap (packer_subnet_id)."
  type        = string
}

variable "release_sha" {
  description = "Git commit the image is built from."
  type        = string
}

variable "release_tarball" {
  description = "Path to the release tarball produced by ops/scripts/ci/package-release.sh."
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t3.medium"
}

locals {
  timestamp = regex_replace(timestamp(), "[- TZ:]", "")
}

source "amazon-ebs" "conduit_node" {
  region                      = var.region
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  associate_public_ip_address = true
  ssh_username                = "ec2-user"

  # The builder is reachable over SSH only from the runner that is baking it,
  # through a throw-away key pair and security group Packer creates and deletes.
  temporary_security_group_source_public_ip = true

  ami_name        = "conduit-node-${var.release_sha}-${local.timestamp}"
  ami_description = "Conduit node (app + ops) release ${var.release_sha}"

  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-kernel-*-x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["amazon"]
    most_recent = true
  }

  # IMDSv2 only, on the builder and as the default of every instance launched from the image.
  imds_support = "v2.0"
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  launch_block_device_mappings {
    device_name           = "/dev/xvda"
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name      = "conduit-node-${var.release_sha}"
    Project   = "conduit"
    Release   = var.release_sha
    BuiltBy   = "packer"
    BaseImage = "al2023"
  }
  snapshot_tags = {
    Project = "conduit"
    Release = var.release_sha
  }
  run_tags = {
    Name    = "packer-conduit-${var.release_sha}"
    Project = "conduit"
  }
}

build {
  name    = "conduit-node"
  sources = ["source.amazon-ebs.conduit_node"]

  provisioner "file" {
    source      = var.release_tarball
    destination = "/tmp/release.tar.gz"
  }

  provisioner "ansible" {
    playbook_file   = "${path.root}/../ansible/playbooks/site.yml"
    user            = "ec2-user"
    use_proxy       = false
    extra_arguments = ["--extra-vars", "release_sha=${var.release_sha} release_tarball=/tmp/release.tar.gz"]
    ansible_env_vars = [
      "ANSIBLE_HOST_KEY_CHECKING=False",
      "ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg",
      "ANSIBLE_FORCE_COLOR=1",
    ]
  }

  # Last step: no SSH on the resulting image (access is SSM Session Manager only),
  # and nothing from the build leaks into it.
  provisioner "shell" {
    inline = [
      "sudo systemctl mask sshd.service sshd.socket",
      "sudo rm -f /home/ec2-user/.ssh/authorized_keys /root/.ssh/authorized_keys",
      "sudo truncate -s 0 /var/log/messages /var/log/secure /var/log/audit/audit.log || true",
      "sudo cloud-init clean --logs --seed",
      "sudo rm -rf /tmp/* /var/tmp/* /root/.bash_history /home/ec2-user/.bash_history",
    ]
  }

  post-processor "manifest" {
    output     = "packer-manifest.json"
    strip_path = true
    custom_data = {
      release_sha = var.release_sha
    }
  }
}
