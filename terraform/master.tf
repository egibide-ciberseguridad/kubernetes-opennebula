resource "opennebula_virtual_machine" "master" {

  depends_on = [
    opennebula_virtual_machine.haproxy,
    opennebula_virtual_network_address_range.cluster
  ]

  template_id = data.opennebula_template.template.id

  name = "kube-master"

  sched_requirements    = "ID=${local.opennebula.limits.master.host}"
  sched_ds_requirements = "ID=${local.opennebula.limits.master.system_ds}"

  cpu    = local.opennebula.limits.master.cpu
  vcpu   = local.opennebula.limits.master.vcpu
  memory = local.opennebula.limits.master.memory

  lock = local.opennebula.vm.locked ? "USE" : "UNLOCK"

  context = {
    NETWORK        = "YES"
    SET_HOSTNAME   = "$NAME"
    SSH_PUBLIC_KEY = join("\n", [
      join("\n", split("|", replace(var.SSH_PUBLIC_KEY, "/[\"']/", ""))),
      file("~/.ssh/id_ed25519.pub")
    ])
  }

  nic {
    model      = "virtio"
    network_id = opennebula_virtual_network.cluster.id
  }

  disk {
    disk_label = "sistema"
    image_id = data.opennebula_template.template.disk[0].image_id
    target   = "vda"
    size     = local.opennebula.limits.master.disk
  }
}

resource "terraform_data" "hosts_master" {
  depends_on = [
    opennebula_virtual_machine.master
  ]

  provisioner "file" {
    connection {
      host         = local.master.name
      user         = "root"
      private_key  = file("~/.ssh/id_ed25519")
      bastion_host = local.ansible.connect_to_public_ip ? local.haproxy.connection_ip : ""
    }

    content     = local.hosts
    destination = "/etc/hosts"
  }
}

resource "terraform_data" "ansible_master" {
  depends_on = [
    terraform_data.hosts_master,
    terraform_data.ansible_haproxy_upgrade,
  ]

  provisioner "local-exec" {
    quiet   = true
    command = <<EOT
      ANSIBLE_HOST_KEY_CHECKING=False \
      ANSIBLE_FORCE_COLOR=True \
      ansible-playbook \
        -i "${local.master.name}," \
        --ssh-common-args '${local.ssh_proxy}' \
        --extra-vars "haproxy_connection_ip=${local.haproxy.connection_ip}" \
        --extra-vars "node_ip=${local.master.private_ip}" \
        /ansible/common-playbook.yml
    EOT
  }

  provisioner "local-exec" {
    quiet   = true
    command = <<EOT
      ANSIBLE_HOST_KEY_CHECKING=False \
      ANSIBLE_FORCE_COLOR=True \
      ansible-playbook \
        -i "${local.master.name}," \
        --ssh-common-args '${local.ssh_proxy}' \
        --extra-vars "haproxy_connection_ip=${local.haproxy.connection_ip}" \
        --extra-vars "node_ip=${local.master.private_ip}" \
        --extra-vars "haproxy_ip=${local.haproxy.private_ip}" \
        /ansible/master-playbook.yml
    EOT
  }

  provisioner "local-exec" {
    quiet   = true
    command = <<EOT
      mkdir -p /root/.kube
        scp ${local.ssh_proxy} \
          -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@${local.master.name}:/root/.kube/config /root/.kube/config
    EOT
  }
}

locals {
  master = {
    name          = opennebula_virtual_machine.master.name
    private_ip    = opennebula_virtual_machine.master.nic[0].computed_ip
    public_ip     = lookup(local.ip_publica, opennebula_virtual_machine.master.nic[0].computed_ip, "")
    connection_ip = (local.ansible.connect_to_public_ip ?
      lookup(local.ip_publica, opennebula_virtual_machine.master.nic[0].computed_ip, "") :
      opennebula_virtual_machine.master.nic[0].computed_ip)
  }
}

output "master" {
  value = local.master
}
