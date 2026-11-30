#!/usr/bin/env bash
# Startet einen lokalen Dovecot-IMAP-Server für den Test core/tests/imap_live.rs.
# Nur für Tests (Linux, ohne Verschlüsselung, Port 1143). Danach:
#   MAIL42_TEST_IMAP=127.0.0.1:1143:kai@test.example:geheim cargo test -p mail42-core --test imap_live
set -euo pipefail
SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO="sudo"
command -v dovecot >/dev/null || { $SUDO apt-get update -qq && DEBIAN_FRONTEND=noninteractive $SUDO apt-get install -y -qq dovecot-imapd; }
id mailtest >/dev/null 2>&1 || $SUDO useradd -m mailtest
D=/srv/mail42-imap-test
$SUDO mkdir -p $D/run $D/mail
$SUDO chown -R mailtest $D/mail
$SUDO tee $D/dovecot.conf >/dev/null <<CONF
protocols = imap
listen = 127.0.0.1
base_dir = $D/run
log_path = $D/dovecot.log
ssl = no
disable_plaintext_auth = no
auth_mechanisms = plain login
mail_location = maildir:$D/mail/%u
passdb {
  driver = passwd-file
  args = scheme=PLAIN $D/users
}
userdb {
  driver = static
  args = uid=mailtest gid=mailtest home=$D/mail/%u
}
service imap-login {
  inet_listener imap {
    port = 1143
  }
  inet_listener imaps {
    port = 0
  }
}
namespace inbox {
  inbox = yes
  separator = /
  mailbox Sent {
    special_use = \Sent
    auto = create
  }
  mailbox Drafts {
    special_use = \Drafts
    auto = create
  }
  mailbox "Gelöschte Elemente" {
    special_use = \Trash
    auto = create
  }
}
CONF
echo "kai@test.example:{PLAIN}geheim" | $SUDO tee $D/users >/dev/null
$SUDO chmod 644 $D/users
$SUDO dovecot -c $D/dovecot.conf
sleep 1
echo "IMAP-Testserver läuft auf 127.0.0.1:1143"
