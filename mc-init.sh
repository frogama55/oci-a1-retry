#!/bin/bash
# Minecraft Java (Paper) server bootstrap for Oracle Cloud A1 (Ubuntu, arm64)
set -eux
exec > >(tee -a /var/log/mc-setup.log) 2>&1

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y curl python3 netfilter-persistent iptables-persistent

# --- Java (Eclipse Temurin, latest LTS that the current Minecraft needs) ---
mkdir -p /opt/java
for V in 25 21; do
  if curl -fL "https://api.adoptium.net/v3/binary/latest/${V}/ga/linux/aarch64/jre/hotspot/normal/eclipse" -o /tmp/jre.tgz; then
    tar -xzf /tmp/jre.tgz -C /opt/java
    JDIR=$(ls -d /opt/java/jdk-${V}* | head -n1)
    ln -sfn "$JDIR" /opt/java/current
    break
  fi
done
/opt/java/current/bin/java -version

# --- User & directory ---
id minecraft || useradd -r -m -d /opt/minecraft -s /bin/bash minecraft
cd /opt/minecraft

# --- Paper (latest version with a STABLE build) ---
python3 - <<'PY'
import json, urllib.request
UA = {"User-Agent": "mc-oracle-setup/1.0"}
def get(u):
    return json.load(urllib.request.urlopen(urllib.request.Request(u, headers=UA)))
proj = get("https://fill.papermc.io/v3/projects/paper")
versions = [v for group in proj["versions"].values() for v in group]
for v in versions:  # newest first
    try:
        b = get(f"https://fill.papermc.io/v3/projects/paper/versions/{v}/builds/latest")
    except Exception:
        continue
    if b.get("channel") == "STABLE":
        url = b["downloads"]["server:default"]["url"]
        urllib.request.urlretrieve(url, "/opt/minecraft/paper.jar")
        open("/opt/minecraft/VERSION", "w").write(f"{v} build {b['id']}\n")
        break
else:
    raise SystemExit("no stable Paper build found")
PY

# --- Server config ---
RCON_PW=$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)
echo "eula=true" > eula.txt
cat > server.properties <<EOF
motd=Oracle Minecraft Server
max-players=10
white-list=true
enforce-whitelist=true
online-mode=true
view-distance=10
simulation-distance=8
enable-rcon=true
rcon.port=25575
rcon.password=${RCON_PW}
EOF
chown -R minecraft:minecraft /opt/minecraft

# --- RCON helper: `sudo mc <command>` e.g. `sudo mc whitelist add Steve` ---
cat > /usr/local/bin/mc <<'PY'
#!/usr/bin/env python3
import socket, struct, sys, re
pw = re.search(r"^rcon\.password=(.*)$", open("/opt/minecraft/server.properties").read(), re.M).group(1)
s = socket.create_connection(("127.0.0.1", 25575), 5)
def send(i, t, body):
    p = struct.pack("<ii", i, t) + body.encode() + b"\x00\x00"
    s.sendall(struct.pack("<i", len(p)) + p)
    ln = struct.unpack("<i", s.recv(4))[0]
    d = b""
    while len(d) < ln:
        d += s.recv(ln - len(d))
    return d[8:-2].decode(errors="replace")
send(1, 3, pw)
print(send(2, 2, " ".join(sys.argv[1:])))
PY
chmod 755 /usr/local/bin/mc

# --- systemd service (heap sized to the VM, pre-touched so the VM never looks idle) ---
MEM_GB=$(awk '/MemTotal/{print int($2/1048576)}' /proc/meminfo)
if [ "$MEM_GB" -ge 10 ]; then HEAP=8G; else HEAP=4G; fi
cat > /etc/systemd/system/minecraft.service <<EOF
[Unit]
Description=Minecraft Paper server
After=network-online.target
Wants=network-online.target

[Service]
User=minecraft
WorkingDirectory=/opt/minecraft
ExecStart=/opt/java/current/bin/java -Xms${HEAP} -Xmx${HEAP} -XX:+AlwaysPreTouch -XX:+UseG1GC -XX:+ParallelRefProcEnabled -XX:MaxGCPauseMillis=200 -XX:+UnlockExperimentalVMOptions -XX:+DisableExplicitGC -XX:G1NewSizePercent=30 -XX:G1MaxNewSizePercent=40 -XX:G1HeapRegionSize=8M -XX:G1ReservePercent=20 -XX:InitiatingHeapOccupancyPercent=15 -jar paper.jar --nogui
ExecStop=/usr/local/bin/mc stop
TimeoutStopSec=90
Restart=on-failure
RestartSec=15

[Install]
WantedBy=multi-user.target
EOF

# --- Daily world backup (keeps 7 days) ---
mkdir -p /opt/minecraft-backups
cat > /etc/cron.d/mc-backup <<'EOF'
30 4 * * * root /usr/local/bin/mc save-off >/dev/null 2>&1; /usr/local/bin/mc save-all flush >/dev/null 2>&1; sleep 10; tar -czf /opt/minecraft-backups/world-$(date +\%F).tgz -C /opt/minecraft world world_nether world_the_end 2>/dev/null; /usr/local/bin/mc save-on >/dev/null 2>&1; find /opt/minecraft-backups -name 'world-*.tgz' -mtime +7 -delete
EOF

# --- Open port 25565 in the OS firewall (Oracle images block it by default) ---
iptables -I INPUT 5 -p tcp --dport 25565 -m state --state NEW -j ACCEPT
netfilter-persistent save

systemctl daemon-reload
systemctl enable --now minecraft
echo "MC SETUP DONE" > /opt/minecraft/SETUP_DONE
