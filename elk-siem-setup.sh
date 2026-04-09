#!/usr/bin/env bash
# =============================================================================
#  ELK SIEM Docker Setup — Automated from A to Z
#  Based on: https://medium.com/@sundaeGAN/setting-up-elk-siem-in-docker-from-a-to-z-e765d8e3b96f
#
#  Stack : Elasticsearch 9.2.3 | Kibana 9.2.3 | Logstash 9.2.3
#          Filebeat (Ubuntu victim) | Hydra (Ubuntu attacker)
#
#  Usage : chmod +x elk-siem-setup.sh && ./elk-siem-setup.sh
# =============================================================================

set -euo pipefail

# ── Colour helpers ────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; exit 1; }
section() { echo -e "\n${BOLD}${GREEN}══ $* ══${RESET}\n"; }

# ── Prerequisites ─────────────────────────────────────────────────────────────
section "Checking Prerequisites"

command -v docker &>/dev/null || error "Docker is not installed / not in PATH. Install Docker Desktop first: https://www.docker.com/products/docker-desktop/"

if ! docker info &>/dev/null; then
    error "Docker daemon is not running. Please start Docker Desktop and re-run the script."
fi
success "Docker is available and running."

# ── Configuration ─────────────────────────────────────────────────────────────
ELK_VERSION="9.2.3"
WORK_DIR="${HOME}/elk-siem"
NETWORK="elastic"

# Victim SSH password (change before use in production!)
VICTIM_ROOT_PASSWORD="VictimPass123!"

# ── Working directory ─────────────────────────────────────────────────────────
section "Creating Working Directory"
mkdir -p "${WORK_DIR}"
cd "${WORK_DIR}"
success "Working directory: ${WORK_DIR}"

# ── Docker network ────────────────────────────────────────────────────────────
section "Setting Up Docker Network"
if docker network ls --format '{{.Name}}' | grep -q "^${NETWORK}$"; then
    warn "Network '${NETWORK}' already exists — skipping creation."
else
    docker network create "${NETWORK}"
    success "Network '${NETWORK}' created."
fi

# =============================================================================
#  1. ELASTICSEARCH
# =============================================================================
section "1 / 5  —  Elasticsearch"

info "Writing elasticsearch.yml …"
cat > "${WORK_DIR}/elasticsearch.yml" <<'EOF'
# Cluster name
cluster.name: "docker-cluster"

# Allows it to be accessed from anywhere
network.host: 0.0.0.0

# Runs it as a single-node mode
discovery.type: single-node

# Disables Elasticsearch Security Features (Testing only — enable in production!)
xpack.security.enabled: false
EOF
success "elasticsearch.yml written."

info "Pulling Elasticsearch ${ELK_VERSION} …"
docker pull "docker.elastic.co/elasticsearch/elasticsearch:${ELK_VERSION}"

# Remove old container if it exists
if docker ps -a --format '{{.Names}}' | grep -q "^es01$"; then
    warn "Container 'es01' already exists — removing it."
    docker rm -f es01
fi

info "Starting Elasticsearch container (es01) …"
docker run --name es01 \
    --net "${NETWORK}" \
    -p 9200:9200 \
    -d \
    -m 1GB \
    -v "${WORK_DIR}/elasticsearch.yml:/usr/share/elasticsearch/config/elasticsearch.yml" \
    "docker.elastic.co/elasticsearch/elasticsearch:${ELK_VERSION}"
success "es01 started."

info "Waiting for Elasticsearch to become healthy (up to 90 s) …"
for i in $(seq 1 18); do
    if curl -s http://localhost:9200 | grep -q "cluster_name"; then
        success "Elasticsearch is up!"
        break
    fi
    if [[ $i -eq 18 ]]; then
        error "Elasticsearch did not respond in time. Check: docker logs es01"
    fi
    echo -n "."
    sleep 5
done

# =============================================================================
#  2. KIBANA
# =============================================================================
section "2 / 5  —  Kibana"

info "Generating encryption key for Kibana …"
ENC_KEY=$(openssl rand -base64 32)
info "Key: ${ENC_KEY}"

info "Writing kibana.yml …"
cat > "${WORK_DIR}/kibana.yml" <<EOF
# Allows it to be accessed from anywhere
server.host: "0.0.0.0"

# Waiting time before shutting down safely
server.shutdownTimeout: "30s"

# Connect to Elasticsearch
elasticsearch.hosts: [ "http://es01:9200" ]

# Enable monitoring UI
monitoring.ui.container.elasticsearch.enabled: true

# Encryption key for saved objects (min 32 chars)
xpack.encryptedSavedObjects.encryptionKey: "${ENC_KEY}"
EOF
success "kibana.yml written."

info "Pulling Kibana ${ELK_VERSION} …"
docker pull "docker.elastic.co/kibana/kibana:${ELK_VERSION}"

if docker ps -a --format '{{.Names}}' | grep -q "^kib01$"; then
    warn "Container 'kib01' already exists — removing it."
    docker rm -f kib01
fi

info "Starting Kibana container (kib01) …"
docker run --name kib01 \
    --net "${NETWORK}" \
    -p 5601:5601 \
    -d \
    -v "${WORK_DIR}/kibana.yml:/usr/share/kibana/config/kibana.yml" \
    "docker.elastic.co/kibana/kibana:${ELK_VERSION}"
success "kib01 started (UI available at http://localhost:5601 in a few minutes)."

# =============================================================================
#  3. LOGSTASH
# =============================================================================
section "3 / 5  —  Logstash"

info "Writing logstash.conf …"
cat > "${WORK_DIR}/logstash.conf" <<'EOF'
input {
    beats {
        port => 5044
    }
}

filter {
    # Tag to confirm logs passed through Logstash
    mutate {
        add_field => { "logstash_passed" => "true" }
    }
}

output {
    stdout { codec => rubydebug }
    elasticsearch {
        hosts => ["http://es01:9200"]
        index => "beat-logs"
    }
}
EOF
success "logstash.conf written."

info "Writing pipelines.yml …"
cat > "${WORK_DIR}/pipelines.yml" <<'EOF'
- pipeline.id: main
  path.config: "/usr/share/logstash/pipeline/logstash.conf"
EOF
success "pipelines.yml written."

info "Pulling Logstash ${ELK_VERSION} …"
docker pull "docker.elastic.co/logstash/logstash:${ELK_VERSION}"

if docker ps -a --format '{{.Names}}' | grep -q "^logstash$"; then
    warn "Container 'logstash' already exists — removing it."
    docker rm -f logstash
fi

info "Starting Logstash container …"
docker run --name logstash \
    --net "${NETWORK}" \
    -p 5044:5044 \
    -d \
    -v "${WORK_DIR}/logstash.conf:/usr/share/logstash/pipeline/logstash.conf" \
    -v "${WORK_DIR}/pipelines.yml:/usr/share/logstash/config/pipelines.yml" \
    "docker.elastic.co/logstash/logstash:${ELK_VERSION}"
success "logstash started."

# =============================================================================
#  4. VICTIM SERVER  (Ubuntu + Filebeat + SSH)
# =============================================================================
section "4 / 5  —  Victim Server (Beats + SSH)"

info "Pulling Ubuntu image …"
docker pull ubuntu:latest

if docker ps -a --format '{{.Names}}' | grep -q "^beats$"; then
    warn "Container 'beats' already exists — removing it."
    docker rm -f beats
fi

info "Starting victim container …"
docker run --name beats \
    --net "${NETWORK}" \
    -d \
    ubuntu:latest sleep infinity
success "Victim container started."

info "Provisioning victim: installing packages, Filebeat, rsyslog, and sshd …"
docker exec beats bash -c '
set -e

# ── System update & base tools ──────────────────────────────────────────────
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl gpg apt-transport-https rsyslog nano openssh-server net-tools

# ── Add Elastic APT repository ───────────────────────────────────────────────
curl -SLfs https://artifacts.elastic.co/GPG-KEY-elasticsearch \
    | gpg --dearmor -o /etc/apt/trusted.gpg.d/elastic.gpg
echo "deb https://artifacts.elastic.co/packages/8.x/apt stable main" \
    | tee /etc/apt/sources.list.d/elastic-8.x.list
apt-get update -qq

# ── Install Filebeat ──────────────────────────────────────────────────────────
apt-get install -y -qq filebeat

# ── Configure Filebeat ────────────────────────────────────────────────────────
cat > /etc/filebeat/filebeat.yml <<FBEOF
filebeat.inputs:
- type: log
  enabled: true
  paths:
    - /var/log/auth.log

output.logstash:
  hosts: ["logstash:5044"]
FBEOF

# ── rsyslog: comment out imklog module so it does not fail in Docker ─────────
sed -i "s/^\(module(load=\"imklog\"\)\)/#\1/" /etc/rsyslog.conf 2>/dev/null || true
sed -i "s/^\(\$ModLoad imklog\)/#\1/" /etc/rsyslog.conf 2>/dev/null || true
rm -f /run/rsyslogd.pid
rsyslogd || true

# ── Configure SSH ─────────────────────────────────────────────────────────────
mkdir -p /run/sshd
sed -i "s/^#*PermitRootLogin.*/PermitRootLogin yes/" /etc/ssh/sshd_config
sed -i "s/^#*PasswordAuthentication.*/PasswordAuthentication yes/" /etc/ssh/sshd_config
/usr/sbin/sshd
'

# Set root password on the victim
info "Setting victim root password …"
docker exec beats bash -c "echo 'root:${VICTIM_ROOT_PASSWORD}' | chpasswd"

# Start Filebeat
info "Starting Filebeat on victim …"
docker exec -d beats bash -c "filebeat -e &>/var/log/filebeat.log &"

success "Victim server provisioned."

# =============================================================================
#  5. ATTACKER SERVER  (Ubuntu + Hydra)
# =============================================================================
section "5 / 5  —  Attacker Server"

if docker ps -a --format '{{.Names}}' | grep -q "^attacker$"; then
    warn "Container 'attacker' already exists — removing it."
    docker rm -f attacker
fi

info "Starting attacker container …"
docker run --name attacker \
    --net "${NETWORK}" \
    -d \
    ubuntu:latest sleep infinity

info "Installing Hydra and openssh-client on attacker …"
docker exec attacker bash -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq hydra openssh-client
'
success "Attacker server provisioned."

# =============================================================================
#  SUMMARY & NEXT STEPS
# =============================================================================
section "Setup Complete!"

echo -e "${BOLD}Container Status:${RESET}"
docker ps --filter "name=es01"      --format "  ${GREEN}✔${RESET}  {{.Names}}\t{{.Status}}"
docker ps --filter "name=kib01"     --format "  ${GREEN}✔${RESET}  {{.Names}}\t{{.Status}}"
docker ps --filter "name=logstash"  --format "  ${GREEN}✔${RESET}  {{.Names}}\t{{.Status}}"
docker ps --filter "name=beats"     --format "  ${GREEN}✔${RESET}  {{.Names}}\t{{.Status}}"
docker ps --filter "name=attacker"  --format "  ${GREEN}✔${RESET}  {{.Names}}\t{{.Status}}"

echo ""
echo -e "${BOLD}Access Points:${RESET}"
echo -e "  Kibana UI       →  ${CYAN}http://localhost:5601${RESET}  (allow ~2 min to fully start)"
echo -e "  Elasticsearch   →  ${CYAN}http://localhost:9200${RESET}"

echo ""
echo -e "${BOLD}Simulate SSH Brute-Force Attack (from attacker container):${RESET}"
echo -e "  ${YELLOW}docker exec -it attacker hydra -l root -x 4:6:a ssh://beats${RESET}"

echo ""
echo -e "${BOLD}View Logs in Kibana:${RESET}"
echo -e "  1. Open http://localhost:5601"
echo -e "  2. Stack Management → Index Management → look for 'beat-logs'"
echo -e "  3. Stack Management → Data Views → Create with pattern 'beat-logs'"
echo -e "  4. Discover → select 'beat-logs' data view"

echo ""
echo -e "${BOLD}Victim Root Password:${RESET} ${RED}${VICTIM_ROOT_PASSWORD}${RESET}"
echo -e "${BOLD}Working Directory:${RESET}    ${WORK_DIR}"
echo ""
echo -e "${YELLOW}⚠  Security note: xpack.security is DISABLED. This setup is for testing only.${RESET}"
