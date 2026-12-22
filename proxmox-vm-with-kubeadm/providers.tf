provider "proxmox" {
  endpoint  = "https://192.168.1.10:8006/"
  api_token = "${var.pm_api_token_id}=${var.pm_api_token_secret}"
  insecure  = true

  ssh {
    agent    = false
    username = "root"
    password = var.pm_ssh_password

    node {
      name    = "proxmox"
      address = "192.168.1.10"
    }
  }
}
