#!/bin/bash
# Group 12: virtualization
. "$(dirname "$0")/lib.sh"
echo "== g12 virt"
m cpu-vmx 'vmx|svm|hypervisor' sh -c 'grep -m1 -oE "vmx|svm|hypervisor" /proc/cpuinfo'
[ -e /dev/kvm ] && pass dev-kvm || skip dev-kvm "nested KVM not exposed in this guest (module kvm not loaded / modules_disabled)"
m qemu-version 'QEMU emulator' qemu-system-x86_64 --version
have qemu-img && { t qemu-img-create qemu-img create -f qcow2 q.qcow2 64M; m qemu-img-info 'qcow2' qemu-img info q.qcow2; t qemu-img-convert qemu-img convert -O raw q.qcow2 q.raw; }
for u in virtqemud virtnetworkd virtstoraged virtnodedevd virtlogd; do printf 'INFO %-14s service=%s socket=%s\n' $u "$(systemctl is-active $u.service 2>&1)" "$(systemctl is-active $u.socket 2>&1)"; done
TMO=60 m virsh-uri 'qemu' virsh -c qemu:///system uri
TMO=60 m virsh-capabilities '<capabilities>' virsh -c qemu:///system capabilities
TMO=60 m virsh-capabilities-selinux 'selinux|<secmodel>' sh -c 'virsh -c qemu:///system capabilities | grep -iE "secmodel|selinux" | head'
TMO=60 m virsh-version 'library: libvirt' virsh -c qemu:///system version
TMO=60 m virsh-list '.' virsh -c qemu:///system list --all
TMO=60 m virsh-net-list '.' virsh -c qemu:///system net-list --all
m virsh-domcapabilities 'domainCapabilities' sh -c 'virsh -c qemu:///system domcapabilities 2>&1 | head -3'
echo "-- define/start/destroy a tiny domain (TCG, kernel boot only)"
K=/boot/vmlinuz-linux-hardened-custom
cat > d.xml <<X
<domain type='qemu'><name>fcdom</name><memory unit='MiB'>128</memory><vcpu>1</vcpu>
<os><type arch='x86_64' machine='q35'>hvm</type><kernel>$K</kernel><cmdline>console=ttyS0 panic=-1</cmdline></os>
<devices><serial type='file'><source path='/var/lib/libvirt/fc-serial.log'/><target port='0'/></serial><console type='pty'/></devices>
<seclabel type='dynamic' model='selinux'/></domain>
X
TMO=60 t virsh-define virsh -c qemu:///system define d.xml
TMO=90 t virsh-start virsh -c qemu:///system start fcdom
sleep 5; m virsh-domstate 'running|paused|shut off' virsh -c qemu:///system domstate fcdom
m svirt-label 'svirt_t|qemu|c[0-9]+' sh -c 'ps -eZ | grep qemu-system | head -2'
m virsh-dumpxml-seclabel 'seclabel' sh -c 'virsh -c qemu:///system dumpxml fcdom | grep -i seclabel'
sleep 5; m guest-kernel-boots 'Linux version|Kernel command line|Booting' sh -c 'cat /var/lib/libvirt/fc-serial.log 2>/dev/null | head -5'
virsh -c qemu:///system destroy fcdom >/dev/null 2>&1; virsh -c qemu:///system undefine fcdom >/dev/null 2>&1; rm -f /var/lib/libvirt/fc-serial.log
echo "-- plain qemu TCG boot to the kernel banner"
(timeout 25 qemu-system-x86_64 -machine q35 -accel tcg -m 128 -kernel $K -append 'console=ttyS0 panic=-1' -display none -serial file:qs.log -no-reboot >/dev/null 2>&1; true); m qemu-tcg-boot 'Linux version' sh -c 'head -3 qs.log'
have hardarch-vm && m hardarch-vm-help '.' sh -c 'hardarch-vm --help 2>&1 | head -5' || skip hardarch-vm "helper not installed (ls /usr/bin/hardarch-*: $(ls /usr/bin/hardarch-* | tr '\n' ' '))"
fin
