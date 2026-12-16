#!/usr/bin/env bash
# Test-Mailserver für die nächtlichen Tests: Dovecot (IMAP, ohne Verschlüsselung, nur für Tests).
#   Port 1143, Benutzer kai@, anna@, gross@test.example, Passwort „geheim“.
#   LISTEN=0.0.0.0 macht ihn auch für den Android-Emulator (10.0.2.2) erreichbar.
# Befehlszeilen sind wie bei Strato auf 20 KB begrenzt (Kai 16.12.2026: „Command line too long“).
set -euo pipefail
SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO="sudo"
command -v dovecot >/dev/null || { $SUDO apt-get update -qq && DEBIAN_FRONTEND=noninteractive $SUDO apt-get install -y -qq dovecot-imapd; }
id mailtest >/dev/null 2>&1 || $SUDO useradd -m mailtest
D=/srv/mail42-e2e
$SUDO mkdir -p $D/run $D/mail
$SUDO chown -R mailtest $D/mail
$SUDO tee $D/dovecot.conf >/dev/null <<CONF
protocols = imap
listen = ${LISTEN:-127.0.0.1}
base_dir = $D/run
log_path = $D/dovecot.log
ssl = no
disable_plaintext_auth = no
auth_mechanisms = plain login
mail_location = maildir:$D/mail/%u
imap_max_line_length = 20000
mail_max_userip_connections = 200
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
    port = ${PORT:-1143}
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
    auto = subscribe
  }
  mailbox Drafts {
    special_use = \Drafts
    auto = subscribe
  }
  mailbox "Gelöschte Elemente" {
    special_use = \Trash
    auto = subscribe
  }
  mailbox Archiv {
    special_use = \Archive
    auto = subscribe
  }
}
CONF
for u in kai anna gross; do echo "$u@test.example:{PLAIN}geheim"; done | $SUDO tee $D/users >/dev/null
$SUDO chmod 644 $D/users
$SUDO dovecot -c $D/dovecot.conf
sleep 1
echo "Test-Mailserver läuft auf ${LISTEN:-127.0.0.1}:${PORT:-1143}"
