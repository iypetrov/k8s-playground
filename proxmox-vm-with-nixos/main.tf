locals {
  node_name         = "proxmox"
  vm_name           = "proxmox-vm-with-nixos"
  bridge            = "vmbr0"
  nic_model         = "virtio"
  snippet_datastore = "local-lvm"
  import_datastore  = "local"
  cores             = 4
  memory            = 8192
  disk_size         = 15
  nixos_url         = "https://github.com/iypetrov/k8s-playground/releases/download/nixos-b102e9c9e198cd9425739b5c5b98f0fed67cc34a/nixos.qcow2"
}

resource "proxmox_download_file" "nixos_image" {
  content_type = "import"
  datastore_id = local.import_datastore
  node_name    = local.node_name
  url          = local.nixos_url
  file_name    = "nixos.qcow2"
}

resource "proxmox_virtual_environment_vm" "this" {
  name      = local.vm_name
  node_name = local.node_name

  agent {
    enabled = true
  }

  operating_system {
    type = "l26"
  }

  serial_device {
    device = "socket"
  }

  cpu {
    cores = local.cores
    type  = "host"
  }

  memory {
    dedicated = local.memory
  }

  disk {
    datastore_id = local.snippet_datastore
    import_from  = proxmox_download_file.nixos_image.id
    interface    = "scsi0"
    size         = local.disk_size
  }

  network_device {
    bridge = local.bridge
    model  = local.nic_model
  }

  lifecycle {
    replace_triggered_by = [
      proxmox_download_file.nixos_image.id,
    ]
  }
}
