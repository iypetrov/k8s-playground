locals {
  node_name         = "proxmox"
  vm_name           = "proxmox-vm-with-kubeadm"
  bridge            = "vmbr0"
  nic_model         = "virtio"
  disk_datastore    = "local-lvm"
  snippet_datastore = "local"
  cores             = 4
  memory            = 8192
  disk_size         = 15
  private_ip        = "192.168.1.19/24"
  new_private_ip    = "192.168.1.20/24"
  gateway           = "192.168.1.1"
}

resource "proxmox_download_file" "debian_13" {
  content_type = "import"
  datastore_id = local.snippet_datastore
  node_name    = local.node_name
  url          = "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-amd64.qcow2"
  file_name    = "debian-13-generic-amd64.qcow2"
}

resource "proxmox_virtual_environment_file" "user_data" {
  content_type = "snippets"
  datastore_id = local.snippet_datastore
  node_name    = local.node_name

  source_raw {
    file_name = "user-data.yaml"
    data = <<-EOF
      #cloud-config
      ssh_pwauth: true
      users:
        - name: debian
          groups: [sudo]
          sudo: ALL=(ALL) NOPASSWD:ALL
          shell: /bin/bash
          lock_passwd: false
          plain_text_passwd: debian
      chpasswd:
        expire: false
      runcmd:
        - ${jsonencode(templatefile("${path.module}/main.sh.tftpl", {
    private_ip     = split("/", local.private_ip)[0]
    new_private_ip = split("/", local.new_private_ip)[0]
    }))}
    EOF
  }
}

resource "proxmox_virtual_environment_vm" "this" {
  name      = local.vm_name
  node_name = local.node_name

  agent {
    enabled = false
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
    datastore_id = local.disk_datastore
    import_from  = proxmox_download_file.debian_13.id
    interface    = "scsi0"
    size         = local.disk_size
  }

  network_device {
    bridge = local.bridge
    model  = local.nic_model
  }

  initialization {
    datastore_id = local.disk_datastore

    ip_config {
      ipv4 {
        address = local.private_ip
        gateway = local.gateway
      }
    }

    user_data_file_id = proxmox_virtual_environment_file.user_data.id
  }

  lifecycle {
    replace_triggered_by = [
      proxmox_virtual_environment_file.user_data.id,
    ]
  }
}
