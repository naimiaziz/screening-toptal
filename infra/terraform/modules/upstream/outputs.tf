output "outputs" {
  description = "layer name -> that layer's root outputs."
  value       = { for k, v in data.terraform_remote_state.layer : k => v.outputs }
}
