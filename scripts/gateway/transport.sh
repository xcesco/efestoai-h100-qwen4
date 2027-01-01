#!/usr/bin/env bash
# Configure the gateway independently of the supervised engine. On startup the
# mounted protocol file overrides the environment; reload changes only nginx.
set -euo pipefail

SECRETS_DIR=/run/secrets
STATE_DIR=/tmp
NGINX_CONFIG=/etc/nginx/nginx.conf
TRANSPORT_FILE=efesto-transport.conf
ACTIVE_FILE=efesto-protocol

fail() { printf 'gateway transport: %s\n' "$*" >&2; return 1; }

desired_protocol() {
    local protocol="${EFESTOAI_PROTOCOL:-http}"
    if [[ -f "$SECRETS_DIR/gateway-protocol" ]]; then
        protocol=$(cat "$SECRETS_DIR/gateway-protocol")
    fi
    case "$protocol" in http|https) printf '%s\n' "$protocol";; *) fail "invalid protocol (expected http or https)";; esac
}

validate_tls() {
    local cert="$SECRETS_DIR/tls/server.crt" key="$SECRETS_DIR/tls/server.key"
    local certpub keypub start end now
    [[ -s "$cert" && -r "$cert" && -s "$key" && -r "$key" ]] || {
        fail "HTTPS requires readable tls/server.crt and tls/server.key in the secrets directory"; return 1;
    }
    start=$(openssl x509 -in "$cert" -noout -startdate) || return 1
    end=$(openssl x509 -in "$cert" -noout -enddate) || return 1
    start=$(date -u -d "${start#notBefore=}" +%s) || return 1
    end=$(date -u -d "${end#notAfter=}" +%s) || return 1
    now=$(date -u +%s)
    (( now >= start && now < end )) || { fail "certificate is not currently valid"; return 1; }
    certpub=$(openssl x509 -in "$cert" -noout -pubkey) || return 1
    keypub=$(openssl pkey -in "$key" -passin pass: -pubout) || return 1
    [[ "$certpub" == "$keypub" ]] || { fail "certificate/private key mismatch"; return 1; }
}

render_transport() {
    local protocol="$1"
    case "$protocol" in
        http)
            printf '%s\n' 'listen 8000;'
            # Opt-in only behind a trusted TLS-terminating reverse proxy.
            # Do not trust any client-supplied forwarding headers.
            case "${EFESTOAI_PROXY_HTTPS:-0}" in
                0) printf '%s\n' 'set $efesto_origin_scheme $scheme;' ;;
                1) printf '%s\n' 'set $efesto_origin_scheme https;' ;;
                *) fail "invalid EFESTOAI_PROXY_HTTPS (expected 0 or 1)"; return 1 ;;
            esac ;;
        https)
            validate_tls || return 1
            printf '%s\n' 'listen 8000 ssl;' \
                "ssl_certificate $SECRETS_DIR/tls/server.crt;" \
                "ssl_certificate_key $SECRETS_DIR/tls/server.key;" \
                'ssl_protocols TLSv1.2 TLSv1.3;' \
                'set $efesto_origin_scheme https;' ;;
        *) fail "invalid protocol"; return 1 ;;
    esac
}

probe() {
    local protocol="$1"
    case "$protocol" in http|https) ;; *) return 1;; esac
    # Internal readiness only: this loopback probe is not a client trust test.
    curl -kfSs --max-time 2 "$protocol://127.0.0.1:8000/health" >/dev/null
}

activate() {
    local protocol="$1" reload="${2:-0}" target="$STATE_DIR/$TRANSPORT_FILE"
    local staged backup="" previous="" attempt
    staged=$(mktemp "$STATE_DIR/efesto-transport.XXXXXX")
    if ! render_transport "$protocol" > "$staged"; then rm -f "$staged"; return 1; fi
    if [[ -f "$target" ]]; then
        backup=$(mktemp "$STATE_DIR/efesto-previous.XXXXXX")
        cp "$target" "$backup"
    fi
    if [[ -f "$STATE_DIR/$ACTIVE_FILE" ]]; then previous=$(cat "$STATE_DIR/$ACTIVE_FILE"); fi
    mv -f "$staged" "$target"
    if nginx -t -c "$NGINX_CONFIG"; then
        if [[ "$reload" == 0 ]]; then
            printf '%s\n' "$protocol" > "$STATE_DIR/$ACTIVE_FILE"
            [[ -z "$backup" ]] || rm -f "$backup"
            return 0
        fi
        if nginx -s reload -c "$NGINX_CONFIG"; then
            for ((attempt=0; attempt<20; attempt++)); do
                if probe "$protocol"; then
                    printf '%s\n' "$protocol" > "$STATE_DIR/$ACTIVE_FILE"
                    [[ -z "$backup" ]] || rm -f "$backup"
                    return 0
                fi
                sleep 1
            done
        fi
    fi
    if [[ -n "$backup" ]]; then mv -f "$backup" "$target"; else rm -f "$target"; fi
    if [[ "$reload" == 1 ]]; then
        if [[ -z "$previous" ]] || ! nginx -t -c "$NGINX_CONFIG" || ! nginx -s reload -c "$NGINX_CONFIG"; then
            fail "reload failed and rollback could not be confirmed"; return 1
        fi
        for ((attempt=0; attempt<20; attempt++)); do
            if probe "$previous"; then fail "reload failed, previous protocol restored"; return 1; fi
            sleep 1
        done
        fail "reload failed; previous configuration restored on disk but health could not be confirmed"; return 1
    fi
    fail "configuration rejected"
}

main() {
    local protocol
    case "${1:-}" in
        prepare) protocol=$(desired_protocol) && activate "$protocol" ;;
        reload) protocol=$(desired_protocol) && activate "$protocol" 1 ;;
        health) probe "$(cat "$STATE_DIR/$ACTIVE_FILE")" ;;
        *) fail "usage: gateway-transport {prepare|reload|health}" ;;
    esac
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
