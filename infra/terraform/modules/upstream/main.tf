# Reads the outputs of lower layers of the same environment from their state files
# (envs/<env>/<layer>.tfstate). Read-only: a layer never writes another layer's state.
data "terraform_remote_state" "layer" {
  for_each = toset(var.layers)
  backend  = "s3"
  config = {
    bucket = var.bucket
    key    = "envs/${var.environment}/${each.key}.tfstate"
    region = var.region
  }
}
