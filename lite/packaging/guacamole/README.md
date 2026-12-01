# Guacamole on wc-beta (desktop on the room's monitor)

Wilson chose this on 2026-12-01 (docs/REMOTE-SCREEN.md, option A). These
are the steps; **nothing here is installed until Wilson has read them and
runs them himself.** It adds one service on wc-beta, on its tailnet
address only. It does not touch the Monitor collector, wc-services or any
other container.

## 1. On wc-desktop (Fedora KDE): turn on KDE's remote desktop

System Settings > Remote Desktop (Plasma 6.1 or newer): turn it on, add a
user name and password for it (not your login password), leave the port at
3389. Then, so only the tailnet can reach it, in a terminal on wc-desktop:

    sudo firewall-cmd --permanent --zone=trusted --add-interface=tailscale0
    sudo firewall-cmd --reload

(Check first with `firewall-cmd --get-active-zones` that `tailscale0` isn't
already in another zone; if it is, say so before running these.)

## 2. On wc-beta: the files

    mkdir -p ~/monitor-guacamole && cd ~/monitor-guacamole
    # copy compose.yaml, guacamole.properties and user-mapping.xml.example
    # from lite/packaging/guacamole/ in the repository into this folder
    cp user-mapping.xml.example user-mapping.xml && chmod 600 user-mapping.xml
    echo "TAILNET_IP=$(tailscale ip -4)" > .env

Edit `user-mapping.xml`: your Guacamole password's SHA-256 (the command is
in the file), wc-desktop's tailnet address, and the KRdp user and password
from step 1.

## 3. Start it

    cd ~/monitor-guacamole && docker compose up -d
    docker compose ps          # both running
    ss -ltn | grep 8085        # must show only the 100.x address

From the laptop or tablet (on the tailnet): `http://<beta tailnet ip>:8085/guacamole/`,
sign in, open wc-desktop.

## Undo

    cd ~/monitor-guacamole && docker compose down && cd && rm -rf ~/monitor-guacamole

and turn Remote Desktop off on wc-desktop.

## How the app uses it

The room's monitor for wc-desktop will get a "Desktop" button next to
"Terminal" (the next step, not built yet) once `model/remote.json` says where Guacamole is
(`{"guacamole": "http://<beta tailnet ip>:8085/guacamole/"}`; a tailnet
address, checked like every session). The Guacamole password is typed in
the app and kept only on that device.
