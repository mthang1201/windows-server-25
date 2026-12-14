packer {
  required_version = ">= 1.14.2"

  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = "= 1.1.8"
    }
    windows-update = {
      source  = "github.com/rgl/windows-update"
      version = "= 0.18.5"
    }
  }
}

variable "iso_path" {
  type    = string
  default = "iso/windows-server-2025-standard-x64.iso"
}

variable "iso_sha256" {
  type = string

  validation {
    condition     = can(regex("^[0-9a-fA-F]{64}$", var.iso_sha256))
    error_message = "Use the 64-character SHA-256 of the Windows ISO."
  }
}

variable "build_password" {
  type      = string
  sensitive = true

  validation {
    condition     = can(regex("^Aa1![0-9a-f]{48}$", var.build_password))
    error_message = "Let scripts/build.sh generate an XML-safe temporary password."
  }
}

variable "work_dir" {
  type = string
}

variable "accelerator" {
  type    = string
  default = "tcg"

  validation {
    condition     = contains(["tcg", "kvm"], var.accelerator)
    error_message = "Use tcg or kvm."
  }
}

variable "cpus" {
  type    = number
  default = 4
}

variable "memory_mb" {
  type    = number
  default = 6144
}

variable "dotnet_superseding_kb" {
  type    = string
  default = ""

  validation {
    condition     = var.dotnet_superseding_kb == "" || can(regex("^KB[0-9]{7}$", var.dotnet_superseding_kb))
    error_message = "Use the KB number of a verified superseding .NET update, for example KB1234567."
  }
}

locals {
  update_search = "IsInstalled=0 and IsHidden=0 and Type='Software' and BrowseOnly=0"
  image_name    = "windows-server-2025-standard.qcow2"
}

source "qemu" "windows_server_2025" {
  iso_url      = abspath(var.iso_path)
  iso_checksum = "sha256:${lower(var.iso_sha256)}"

  output_directory = "${var.work_dir}/disk"
  vm_name          = local.image_name
  format           = "qcow2"
  disk_size        = "80G"
  disk_interface   = "ide"
  net_device       = "e1000"
  machine_type     = "pc"
  accelerator      = var.accelerator
  cpu_model        = var.accelerator == "tcg" ? "max" : "host"
  cpus             = var.cpus
  memory           = var.memory_mb
  headless         = true
  vnc_bind_address = "127.0.0.1"
  boot_wait        = "3s"
  boot_command     = ["<enter><wait><enter><wait><enter>"]

  qemuargs = [
    ["-netdev", "user,id=user.0,hostfwd=tcp:127.0.0.1:{{ .SSHHostPort }}-:5986"],
    ["-serial", "file:${var.work_dir}/finalizer.log"],
  ]

  cd_label = "PACKERSEED"
  cd_content = {
    "Autounattend.xml" = templatefile("${path.root}/scripts/Autounattend.xml.pkrtpl", {
      build_password = var.build_password
    })
    "bootstrap.ps1" = file("${path.root}/scripts/bootstrap.ps1")
  }

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_password = var.build_password
  winrm_use_ssl  = true
  winrm_use_ntlm = true
  winrm_insecure = true
  winrm_port     = 5986
  winrm_timeout  = var.accelerator == "tcg" ? "4h" : "1h"

  shutdown_command = "powershell.exe -NoProfile -Command Start-ScheduledTask -TaskName PackerFinalize"
  shutdown_timeout = var.accelerator == "tcg" ? "1h" : "20m"
}

build {
  sources = ["source.qemu.windows_server_2025"]

  provisioner "powershell" {
    script           = "${path.root}/scripts/check-patches.ps1"
    environment_vars = ["CHECK_PHASE=edition"]
  }

  provisioner "windows-restart" {
    restart_timeout = "1h"
  }

  provisioner "windows-update" {
    search_criteria = local.update_search
    filters         = ["exclude:$_.Title -like '*Preview*'", "include:$true"]
    restart_timeout = "1h"
  }

  provisioner "powershell" {
    script            = "${path.root}/scripts/check-patches.ps1"
    elevated_user     = "SYSTEM"
    elevated_password = ""
    environment_vars  = [
      "CHECK_PHASE=patches",
      "UPDATE_SEARCH=${local.update_search}",
      "DOTNET_SUPERSEDING_KB=${var.dotnet_superseding_kb}",
    ]
  }

  provisioner "file" {
    direction   = "download"
    source      = "C:/Windows/Temp/packer-patch-report.json"
    destination = "${var.work_dir}/patch-report.json"
  }

  provisioner "file" {
    source      = "${path.root}/scripts/finalize.ps1"
    destination = "C:/Windows/Temp/packer-finalize.ps1"
  }

  provisioner "powershell" {
    inline = [
      "$ErrorActionPreference = 'Stop'",
      "$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:/Windows/Temp/packer-finalize.ps1'",
      "Register-ScheduledTask -TaskName PackerFinalize -Action $action -User SYSTEM -RunLevel Highest | Out-Null",
    ]
  }
}
