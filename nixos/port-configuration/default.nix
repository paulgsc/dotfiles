_: {
  # Enable the managed ports system
  networking.managedPorts = {
    enable = true;

    # autoRetire surfaces a reminder in the audit report but does NOT filter ports at
    # build time (Nix eval is pure; no wall-clock access). Review the report manually.
    autoRetire = {
      enable = true;
      daysUntilRetirement = 90;
    };

    generateAuditReport = true;
    enableLogging = false;

    ports = [
      # ═══════════════════════════════════════════════════════════
      # SSH - LAN access for management
      # ═══════════════════════════════════════════════════════════
      {
        port = 22;
        protocol = "tcp";
        service = "openssh";
        description = "SSH remote access (LAN only)";
        externalAccess = false;
        srcSubnets = ["10.0.0.0/24"]; # home LAN subnet
      }

      # ═══════════════════════════════════════════════════════════
      # Web Services
      # ═══════════════════════════════════════════════════════════
      {
        port = 80;
        protocol = "tcp";
        service = "nginx";
        description = "HTTP web server (Caddy reverse proxy)";
        externalAccess = false;
        srcSubnets = ["10.0.0.0/24"]; # LAN access (phone/tablet)
        owner = "docker";
      }

      {
        port = 443;
        protocol = "tcp";
        service = "caddy";
        description = "HTTPS web server (Caddy reverse proxy)";
        externalAccess = false;
        srcSubnets = ["10.0.0.0/24"];
        owner = "docker";
      }

      # ═══════════════════════════════════════════════════════════
      # Application Services
      # ═══════════════════════════════════════════════════════════
      {
        port = 3000;
        protocol = "tcp";
        service = "file-host";
        description = "file_host (paulgsc/server), published on 127.0.0.1 only: the LAN reaches it through Caddy as file-host.home.maishatu.com";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
      }

      # ═══════════════════════════════════════════════════════════
      # Observability Stack — Log Aggregation (paulgsc/server#340)
      # ═══════════════════════════════════════════════════════════
      # Loki, promtail and the docker-socket-proxy in front of it publish
      # NO host port at all (unlike the exporters below, which at least
      # bind loopback) — they only exist on the `monitoring-network`
      # docker bridge, reachable by name (loki:3100, promtail:9080,
      # docker-socket-proxy:2375) from Grafana/Prometheus and each other.
      # `interfaces = ["lo"]` here doesn't claim they're loopback-bound;
      # it's the closest fit in this schema for "no host exposure, so no
      # firewall rule needed" and keeps them in the audit trail.
      {
        port = 3100;
        protocol = "tcp";
        service = "loki";
        description = "Loki log aggregation HTTP API (grpc 9096 unused — single-instance, in-memory ring). auth_enabled: false, so this must never reach the host network; Grafana/Prometheus consume it as loki:3100 over monitoring-network only.";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
        lastUsed = "2026-09-20";
      }

      {
        port = 9080;
        protocol = "tcp";
        service = "promtail";
        description = "Promtail metrics/health endpoint, scraped by Prometheus as promtail:9080 over monitoring-network only.";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
        lastUsed = "2026-09-20";
      }

      {
        port = 2375;
        protocol = "tcp";
        service = "docker-socket-proxy";
        description = "tecnativa/docker-socket-proxy, CONTAINERS-only, fronting the real docker.sock for promtail's container discovery/log-reading. Effectively root-equivalent to whatever can reach it — stays off the host entirely, monitoring-network only.";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
        lastUsed = "2026-09-20";
      }

      # ═══════════════════════════════════════════════════════════
      # Metrics Exporters (localhost only)
      # ═══════════════════════════════════════════════════════════
      {
        port = 7777;
        protocol = "tcp";
        service = "nats-exporter";
        description = "Exports NATS metrics in Prometheus format";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
      }

      {
        port = 8080;
        protocol = "tcp";
        service = "cadvisor";
        description = "cAdvisor container metrics";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
      }

      {
        port = 9100;
        protocol = "tcp";
        service = "node-exporter";
        description = "Node exporter - CPU/system monitoring";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
      }

      {
        port = 9115;
        protocol = "tcp";
        service = "blackbox-exporter";
        description = "Prometheus blackbox exporter";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
      }

      {
        port = 9121;
        protocol = "tcp";
        service = "redis-exporter";
        description = "Exports Redis metrics in Prometheus format";
        externalAccess = false;
        interfaces = ["lo"];
        owner = "docker";
      }

      {
        port = 9256;
        protocol = "tcp";
        service = "node-exporter";
        description = "Process exporter for Prometheus";
        lastUsed = "2025-10-12";
        owner = "docker";
        externalAccess = false;
        interfaces = ["lo"];
      }

      # ═══════════════════════════════════════════════════════════
      # Typst live preview (LAN-restricted)
      # ═══════════════════════════════════════════════════════════
      {
        port = 3141;
        protocol = "tcp";
        service = "typst-preview";
        description = "tinymist live-preview HTTP server (vim binds --data-plane-host nixos.local:3141, matching the browsed URL's host -- tinymist v0.14.18 validates the WebSocket Origin against the bind hostname itself, so a wildcard 0.0.0.0 bind here would make the preview page load but its WebSocket connection fail; this firewall rule still restricts LAN reachability regardless of bind host)";
        externalAccess = false;
        srcSubnets = ["10.0.0.0/24"];
      }

      # `reading` (docs/reading.md) binds both to 127.0.0.1; the Windows
      # browser reaches them through ssh. Listed for the record: no rule.
      {
        port = 3142;
        protocol = "tcp";
        service = "reading-opener";
        description = "reading: opens a clicked code link in tmux's Vim";
        externalAccess = false;
        interfaces = ["lo"];
        lastUsed = "2026-12-29";
      }

      {
        port = 3143;
        protocol = "tcp";
        service = "reading-page";
        description = "reading: the live Typst page (tinymist)";
        externalAccess = false;
        interfaces = ["lo"];
        lastUsed = "2026-12-29";
      }
    ];

    portRanges = [];
  };
}
