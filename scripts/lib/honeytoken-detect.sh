#!/usr/bin/env bash
# honeytoken-detect.sh — probabilistic honeytoken detection library.
# Outputs JSON: {"verdict":"clean|suspicious|likely_honeytoken","confidence":0-100,"flags":[...]}
# Called from engagement-worker, cred-harvest, discovery threads.
# NEVER auto-discards — flags for operator decision only.

set -euo pipefail

# ---------------------------------------------------------------------------
# Known canary AWS account IDs (Thinkst Canary, TruffleHog maintained list)
# ---------------------------------------------------------------------------
readonly -a CANARY_AWS_ACCOUNTS=(
    "171436882533"
    "534261010715"
    "595918949528"
    "717712589309"
    "244530008913"
    "127311923021"
    "canarytokens"
)

# Known canary key prefixes (AWS AKIA keys that map to canary accounts)
readonly -a CANARY_KEY_PATTERNS=(
    "AKIAIOSFODNN7EXAMPLE"
    "AKIAI44QH8DHBEXAMPLE"
    "AKIASP2TPHJSQH"
)

# Thinkst Canary token URL patterns
readonly -a CANARY_URL_PATTERNS=(
    "canarytokens.com"
    "o3n.io"
    ".canary.tools"
    "canarytokens.org"
)

# Deception platform indicators (service banners, headers)
readonly -a DECEPTION_PLATFORMS=(
    "Thinkst"
    "Canary"
    "Attivo"
    "TrapX"
    "Illusive"
    "Acalvio"
    "CounterCraft"
    "Honeyd"
    "Cowrie"
    "Kippo"
    "Dionaea"
    "Conpot"
    "Artillery"
    "OpenCanary"
    "HoneyDB"
)

# Suspicious file paths (common honeytoken placements)
readonly -a SUSPICIOUS_FILE_PATHS=(
    "Desktop/passwords"
    "Desktop/credentials"
    "Desktop/secret"
    "Desktop/bank"
    "Documents/passwords"
    "Documents/credentials"
    "admin_backup"
    "password_backup"
    "creds.txt"
    "passwords.txt"
    "credentials.txt"
    "secret_key"
    "aws_keys"
    "id_rsa.bak"
    ".ssh/authorized_keys2"
)

# ---------------------------------------------------------------------------
# JSON output helpers
# ---------------------------------------------------------------------------
_json_array() {
    local items=("$@")
    local out="["
    local first=true
    for item in "${items[@]}"; do
        if [ "$first" = true ]; then
            first=false
        else
            out+=","
        fi
        out+="\"$(printf '%s' "$item" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e ':a' -e 'N' -e '$!ba' -e 's/\n/\\n/g')\""
    done
    out+="]"
    echo "$out"
}

_result_json() {
    local verdict="$1"
    local confidence="$2"
    shift 2
    local flags=("$@")
    local flags_json
    flags_json=$(_json_array "${flags[@]}")
    printf '{"verdict":"%s","confidence":%d,"flags":%s}\n' "$verdict" "$confidence" "$flags_json"
}

_classify() {
    local confidence="$1"
    if [ "$confidence" -ge 70 ]; then
        echo "likely_honeytoken"
    elif [ "$confidence" -ge 30 ]; then
        echo "suspicious"
    else
        echo "clean"
    fi
}

# ---------------------------------------------------------------------------
# 1. Credential honeytoken detection
# ---------------------------------------------------------------------------
# Usage: honeytoken_check_credential <type> <value> [<metadata_json>]
# Types: aws_key, api_token, password, hash, ssh_key
honeytoken_check_credential() {
    local cred_type="${1:-}"
    local cred_value="${2:-}"
    local metadata="${3:-{}}"
    local confidence=0
    local flags=()

    case "$cred_type" in
        aws_key)
            _check_aws_key "$cred_value" "$metadata"
            return
            ;;
        api_token)
            _check_api_token "$cred_value" "$metadata"
            return
            ;;
        password)
            _check_password "$cred_value" "$metadata"
            return
            ;;
        hash)
            _check_hash "$cred_value" "$metadata"
            return
            ;;
        ssh_key)
            _check_ssh_key "$cred_value" "$metadata"
            return
            ;;
        *)
            _check_generic_credential "$cred_value" "$metadata"
            return
            ;;
    esac
}

_check_aws_key() {
    local key="$1"
    local metadata="$2"
    local confidence=0
    local flags=()

    # Check against known canary key prefixes
    for pattern in "${CANARY_KEY_PATTERNS[@]}"; do
        if [[ "$key" == "$pattern"* ]]; then
            confidence=$((confidence + 90))
            flags+=("matches known canary key prefix: ${pattern:0:10}...")
        fi
    done

    # Check if key contains canary account ID (from STS decode or metadata)
    local account_id=""
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        account_id=$(echo "$metadata" | jq -r '.account_id // empty' 2>/dev/null || true)
    fi
    if [ -n "$account_id" ]; then
        for canary_acct in "${CANARY_AWS_ACCOUNTS[@]}"; do
            if [ "$account_id" = "$canary_acct" ]; then
                confidence=$((confidence + 95))
                flags+=("AWS account ID matches known canary account: $canary_acct")
            fi
        done
    fi

    # Entropy check: canary keys sometimes have low entropy or patterns
    if [[ "$key" =~ ^AKIA[A-Z0-9]{16}$ ]]; then
        local unique_chars
        unique_chars=$(echo "${key:4}" | fold -w1 | sort -u | wc -l)
        if [ "$unique_chars" -lt 6 ]; then
            confidence=$((confidence + 25))
            flags+=("low entropy in key suffix: $unique_chars unique chars")
        fi
    fi

    # Key age check from metadata (recently created + never used = suspicious)
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local created last_used
        created=$(echo "$metadata" | jq -r '.created // empty' 2>/dev/null || true)
        last_used=$(echo "$metadata" | jq -r '.last_used // empty' 2>/dev/null || true)
        if [ -n "$created" ] && [ "$last_used" = "never" ]; then
            confidence=$((confidence + 30))
            flags+=("key created but never used (created: $created)")
        fi
    fi

    # Cap at 100
    [ "$confidence" -gt 100 ] && confidence=100

    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

_check_api_token() {
    local token="$1"
    local metadata="$2"
    local confidence=0
    local flags=()

    # Check for canary URL patterns embedded in token or metadata
    for pattern in "${CANARY_URL_PATTERNS[@]}"; do
        if [[ "$token" == *"$pattern"* ]]; then
            confidence=$((confidence + 85))
            flags+=("token contains canary URL pattern: $pattern")
        fi
    done

    # Check metadata for creation-without-use pattern
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local created last_used scope
        created=$(echo "$metadata" | jq -r '.created // empty' 2>/dev/null || true)
        last_used=$(echo "$metadata" | jq -r '.last_used // empty' 2>/dev/null || true)
        scope=$(echo "$metadata" | jq -r '.scope // empty' 2>/dev/null || true)

        if [ -n "$created" ] && { [ "$last_used" = "never" ] || [ -z "$last_used" ]; }; then
            confidence=$((confidence + 25))
            flags+=("token created but never used")
        fi

        # Overly broad scope on unused token = bait
        if [ "$scope" = "admin" ] || [ "$scope" = "full_access" ] || [ "$scope" = "*" ]; then
            if [ "$last_used" = "never" ] || [ -z "$last_used" ]; then
                confidence=$((confidence + 20))
                flags+=("admin-scope token never used — possible bait")
            fi
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

_check_password() {
    local password="$1"
    local metadata="$2"
    local confidence=0
    local flags=()

    # Common honeytoken password patterns (too obvious, planted)
    local -a bait_patterns=(
        "^P@ssw0rd[0-9]*$"
        "^Welcome[0-9]*!?$"
        "^Changeme[0-9]*!?$"
        "^Admin[0-9]*!?$"
        "^Password[0-9]*!?$"
        "^Summer20[0-9]{2}!?$"
        "^Winter20[0-9]{2}!?$"
        "^Spring20[0-9]{2}!?$"
        "^Fall20[0-9]{2}!?$"
    )

    for pattern in "${bait_patterns[@]}"; do
        if echo "$password" | grep -qiE "$pattern"; then
            # Seasonal/default passwords are common legitimately too
            confidence=$((confidence + 10))
            flags+=("matches common bait password pattern")
            break
        fi
    done

    # Source location matters more than password content
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local source_path
        source_path=$(echo "$metadata" | jq -r '.source_path // empty' 2>/dev/null || true)
        if [ -n "$source_path" ]; then
            for suspicious in "${SUSPICIOUS_FILE_PATHS[@]}"; do
                if [[ "$source_path" == *"$suspicious"* ]]; then
                    confidence=$((confidence + 35))
                    flags+=("found in suspicious location: $source_path")
                    break
                fi
            done
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

_check_hash() {
    local hash="$1"
    local metadata="$2"
    local confidence=0
    local flags=()

    # Known test/honeytoken NTLM hashes
    local -a known_canary_hashes=(
        "31d6cfe0d16ae931b73c59d7e0c089c0"  # empty password NTLM
    )

    local hash_lower
    hash_lower=$(echo "$hash" | tr '[:upper:]' '[:lower:]')
    for known in "${known_canary_hashes[@]}"; do
        if [ "$hash_lower" = "$known" ]; then
            confidence=$((confidence + 15))
            flags+=("matches known empty/default hash")
        fi
    done

    # Check account metadata (the hash alone tells little — context matters)
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local last_logon logon_count
        last_logon=$(echo "$metadata" | jq -r '.last_logon // empty' 2>/dev/null || true)
        logon_count=$(echo "$metadata" | jq -r '.logon_count // empty' 2>/dev/null || true)

        # Never-logged-in account with a hash = planted
        if [ "$last_logon" = "never" ] && [ -n "$logon_count" ] && [ "$logon_count" = "0" ]; then
            confidence=$((confidence + 40))
            flags+=("account never logged in (logon_count=0)")
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

_check_ssh_key() {
    local key_path="$1"
    local metadata="$2"
    local confidence=0
    local flags=()

    # Check if key is in a suspicious location
    for suspicious in "${SUSPICIOUS_FILE_PATHS[@]}"; do
        if [[ "$key_path" == *"$suspicious"* ]]; then
            confidence=$((confidence + 30))
            flags+=("SSH key in suspicious location: $key_path")
            break
        fi
    done

    # Check metadata for planted indicators
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local owner permissions
        owner=$(echo "$metadata" | jq -r '.owner // empty' 2>/dev/null || true)
        permissions=$(echo "$metadata" | jq -r '.permissions // empty' 2>/dev/null || true)

        # SSH key owned by root in user home = suspicious
        if [ "$owner" = "root" ]; then
            confidence=$((confidence + 25))
            flags+=("SSH key owned by root in non-root location")
        fi

        # Overly permissive key (readable by all) = bait
        if [ "$permissions" = "644" ] || [ "$permissions" = "666" ] || [ "$permissions" = "777" ]; then
            confidence=$((confidence + 20))
            flags+=("SSH key has unusual permissions: $permissions")
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

_check_generic_credential() {
    local value="$1"
    local metadata="$2"
    local confidence=0
    local flags=()

    # Check for canary URL patterns
    for pattern in "${CANARY_URL_PATTERNS[@]}"; do
        if [[ "$value" == *"$pattern"* ]]; then
            confidence=$((confidence + 80))
            flags+=("contains canary infrastructure URL: $pattern")
        fi
    done

    # Source path check
    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local source_path
        source_path=$(echo "$metadata" | jq -r '.source_path // empty' 2>/dev/null || true)
        if [ -n "$source_path" ]; then
            for suspicious in "${SUSPICIOUS_FILE_PATHS[@]}"; do
                if [[ "$source_path" == *"$suspicious"* ]]; then
                    confidence=$((confidence + 30))
                    flags+=("found in suspicious location: $source_path")
                    break
                fi
            done
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

# ---------------------------------------------------------------------------
# 2. File honeytoken detection
# ---------------------------------------------------------------------------
# Usage: honeytoken_check_file <path> <metadata_json>
# metadata: {"owner":"root","permissions":"644","size":128,"mtime":"2024-01-01","ctime":"2024-12-20"}
honeytoken_check_file() {
    local filepath="$1"
    local metadata="${2:-{}}"
    local confidence=0
    local flags=()

    # Check against suspicious file paths
    for suspicious in "${SUSPICIOUS_FILE_PATHS[@]}"; do
        if [[ "$filepath" == *"$suspicious"* ]]; then
            confidence=$((confidence + 35))
            flags+=("filename matches honeytoken pattern: $suspicious")
            break
        fi
    done

    if command -v jq &>/dev/null && [ "$metadata" != "{}" ]; then
        local owner permissions size mtime ctime

        owner=$(echo "$metadata" | jq -r '.owner // empty' 2>/dev/null || true)
        permissions=$(echo "$metadata" | jq -r '.permissions // empty' 2>/dev/null || true)
        size=$(echo "$metadata" | jq -r '.size // empty' 2>/dev/null || true)
        mtime=$(echo "$metadata" | jq -r '.mtime // empty' 2>/dev/null || true)
        ctime=$(echo "$metadata" | jq -r '.ctime // empty' 2>/dev/null || true)

        # Root-owned credential file in user space
        if [ "$owner" = "root" ] && [[ "$filepath" == */home/* || "$filepath" == */Users/* ]]; then
            confidence=$((confidence + 25))
            flags+=("root-owned file in user home directory")
        fi

        # Suspiciously small file (placeholder with just a token)
        if [ -n "$size" ] && [ "$size" -lt 200 ] 2>/dev/null; then
            if [[ "$filepath" == *password* || "$filepath" == *credential* || "$filepath" == *secret* ]]; then
                confidence=$((confidence + 15))
                flags+=("small credential file ($size bytes) — possible planted token")
            fi
        fi

        # Recently created but old modification time (backdated)
        if [ -n "$mtime" ] && [ -n "$ctime" ]; then
            local mtime_epoch ctime_epoch
            mtime_epoch=$(date -d "$mtime" +%s 2>/dev/null || echo 0)
            ctime_epoch=$(date -d "$ctime" +%s 2>/dev/null || echo 0)
            if [ "$mtime_epoch" -gt 0 ] && [ "$ctime_epoch" -gt 0 ]; then
                local diff=$(( ctime_epoch - mtime_epoch ))
                # ctime much newer than mtime = file was placed recently but mtime faked
                if [ "$diff" -gt 86400 ]; then
                    confidence=$((confidence + 30))
                    flags+=("ctime/mtime discrepancy: file appears backdated")
                fi
            fi
        fi

        # World-readable credential file
        if [ "$permissions" = "644" ] || [ "$permissions" = "666" ] || [ "$permissions" = "777" ]; then
            if [[ "$filepath" == *password* || "$filepath" == *credential* || "$filepath" == *secret* || "$filepath" == *key* ]]; then
                confidence=$((confidence + 15))
                flags+=("credential file is world-readable: $permissions")
            fi
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

# Known canary infrastructure IPs (passive check — no DNS lookup needed)
# Exported for callers that resolve IPs independently and check against this list.
# shellcheck disable=SC2034
readonly -a CANARY_IPS=(
    "52.18.63.80"
    "54.246.178.237"
    "canarytokens.com"
)

# ---------------------------------------------------------------------------
# 3. DNS honeytoken detection
# ---------------------------------------------------------------------------
# Usage: honeytoken_check_dns <domain> [--active]
# Default: passive-only (pattern + known-IP matching). --active enables dig
# lookups, which can trigger canary alerting on monitored domains.
honeytoken_check_dns() {
    local domain="$1"
    local mode="passive"
    if [ "${2:-}" = "--active" ]; then
        mode="active"
    fi
    local confidence=0
    local flags=()

    # Check against known canary domains
    for pattern in "${CANARY_URL_PATTERNS[@]}"; do
        if [[ "$domain" == *"$pattern"* ]]; then
            confidence=$((confidence + 90))
            flags+=("domain matches known canary infrastructure: $pattern")
        fi
    done

    if [ "$mode" = "active" ]; then
        # TXT record canary tokens (many platforms embed tracking in TXT)
        # WARNING: this lookup itself can trigger canary detection
        if command -v dig &>/dev/null; then
            local txt_records
            txt_records=$(dig +short TXT "$domain" 2>/dev/null || true)
            for pattern in "${CANARY_URL_PATTERNS[@]}"; do
                if [[ "$txt_records" == *"$pattern"* ]]; then
                    confidence=$((confidence + 70))
                    flags+=("TXT record references canary infrastructure: $pattern")
                fi
            done
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

# ---------------------------------------------------------------------------
# 4. AD account honeytoken detection
# ---------------------------------------------------------------------------
# Usage: honeytoken_check_ad_account <metadata_json>
# metadata: {"samaccountname":"honey_admin","last_logon":"never","logon_count":0,
#            "pwd_last_set":"2024-01-01","pwd_never_expires":true,
#            "member_of":["Domain Admins"],"description":"","created":"2024-12-01"}
honeytoken_check_ad_account() {
    local metadata="${1:-{}}"
    local confidence=0
    local flags=()

    if ! command -v jq &>/dev/null; then
        echo '{"verdict":"clean","confidence":0,"flags":["jq not available for AD analysis"]}'
        return
    fi

    local samaccountname last_logon logon_count pwd_never_expires member_of description created pwd_last_set
    samaccountname=$(echo "$metadata" | jq -r '.samaccountname // empty' 2>/dev/null || true)
    last_logon=$(echo "$metadata" | jq -r '.last_logon // empty' 2>/dev/null || true)
    logon_count=$(echo "$metadata" | jq -r '.logon_count // 0' 2>/dev/null || true)
    pwd_never_expires=$(echo "$metadata" | jq -r '.pwd_never_expires // false' 2>/dev/null || true)
    member_of=$(echo "$metadata" | jq -r '.member_of // [] | join(",")' 2>/dev/null || true)
    description=$(echo "$metadata" | jq -r '.description // empty' 2>/dev/null || true)
    created=$(echo "$metadata" | jq -r '.created // empty' 2>/dev/null || true)
    pwd_last_set=$(echo "$metadata" | jq -r '.pwd_last_set // empty' 2>/dev/null || true)

    # Never logged in
    if [ "$last_logon" = "never" ] || { [ -n "$logon_count" ] && [ "$logon_count" = "0" ]; }; then
        confidence=$((confidence + 25))
        flags+=("account never logged in (logon_count=$logon_count)")
    fi

    # Password never expires on a never-used account
    if [ "$pwd_never_expires" = "true" ]; then
        if [ "$logon_count" = "0" ] || [ "$last_logon" = "never" ]; then
            confidence=$((confidence + 25))
            flags+=("password never expires on unused account")
        fi
    fi

    # High-privilege group membership on unused account
    local -a high_priv_groups=("Domain Admins" "Enterprise Admins" "Schema Admins" "Administrators" "Account Operators" "Backup Operators")
    for group in "${high_priv_groups[@]}"; do
        if [[ "$member_of" == *"$group"* ]]; then
            if [ "$logon_count" = "0" ] || [ "$last_logon" = "never" ]; then
                confidence=$((confidence + 30))
                flags+=("high-privilege group ($group) on unused account")
                break
            fi
        fi
    done

    # Suspicious account name patterns
    local -a honey_name_patterns=("honey" "canary" "decoy" "trap" "admin_backup" "svc_test" "test_admin" "break_glass")
    local name_lower
    name_lower=$(echo "$samaccountname" | tr '[:upper:]' '[:lower:]')
    for pattern in "${honey_name_patterns[@]}"; do
        if [[ "$name_lower" == *"$pattern"* ]]; then
            confidence=$((confidence + 15))
            flags+=("account name matches honeytoken naming pattern: $pattern")
            break
        fi
    done

    # Empty description on privileged account (legit service accounts usually documented)
    if [ -z "$description" ] && [[ "$member_of" == *"Admin"* ]]; then
        confidence=$((confidence + 10))
        flags+=("no description on privileged account")
    fi

    # Recently created but password set long ago (backdated)
    if [ -n "$created" ] && [ -n "$pwd_last_set" ]; then
        local created_epoch pwd_epoch
        created_epoch=$(date -d "$created" +%s 2>/dev/null || echo 0)
        pwd_epoch=$(date -d "$pwd_last_set" +%s 2>/dev/null || echo 0)
        if [ "$created_epoch" -gt 0 ] && [ "$pwd_epoch" -gt 0 ]; then
            local diff=$(( created_epoch - pwd_epoch ))
            if [ "$diff" -gt 86400 ]; then
                confidence=$((confidence + 20))
                flags+=("account created after password was set — possible backdating")
            fi
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

# ---------------------------------------------------------------------------
# 5. Network service honeytoken (honeypot) detection
# ---------------------------------------------------------------------------
# Usage: honeytoken_check_service <metadata_json>
# metadata: {"host":"10.0.0.5","port":22,"banner":"SSH-2.0-OpenSSH_8.9",
#            "expected_by_providentia":false,"response_time_ms":2}
honeytoken_check_service() {
    local metadata="${1:-{}}"
    local confidence=0
    local flags=()

    if ! command -v jq &>/dev/null; then
        echo '{"verdict":"clean","confidence":0,"flags":["jq not available for service analysis"]}'
        return
    fi

    local port banner expected response_time
    port=$(echo "$metadata" | jq -r '.port // 0' 2>/dev/null || true)
    banner=$(echo "$metadata" | jq -r '.banner // empty' 2>/dev/null || true)
    expected=$(echo "$metadata" | jq -r 'if .expected_by_providentia == false then "false" elif .expected_by_providentia == true then "true" else "unknown" end' 2>/dev/null || true)
    response_time=$(echo "$metadata" | jq -r '.response_time_ms // -1' 2>/dev/null || true)

    # Service not expected by Providentia
    if [ "$expected" = "false" ]; then
        confidence=$((confidence + 25))
        flags+=("service on port $port not expected by Providentia")
    fi

    # Banner matches known deception platforms
    local banner_lower
    banner_lower=$(echo "$banner" | tr '[:upper:]' '[:lower:]')
    for platform in "${DECEPTION_PLATFORMS[@]}"; do
        local platform_lower
        platform_lower=$(echo "$platform" | tr '[:upper:]' '[:lower:]')
        if [[ "$banner_lower" == *"$platform_lower"* ]]; then
            confidence=$((confidence + 60))
            flags+=("banner matches deception platform: $platform")
            break
        fi
    done

    # Suspiciously fast response (honeypots often respond faster than real services)
    if [ "$response_time" -ge 0 ] && [ "$response_time" -lt 2 ] 2>/dev/null; then
        confidence=$((confidence + 10))
        flags+=("sub-2ms response time — possible low-latency honeypot")
    fi

    # Multiple high-value services on unexpected host
    # (caller should aggregate — this checks single service indicators)

    # Common honeypot port patterns (high-value services on non-standard infra)
    local -a honeypot_port_combos=(3389 445 1433 3306 5432 6379 27017 9200 8080 8443)
    if [ "$expected" = "false" ]; then
        for hp in "${honeypot_port_combos[@]}"; do
            if [ "$port" = "$hp" ]; then
                confidence=$((confidence + 10))
                flags+=("high-value port $port on unexpected host")
                break
            fi
        done
    fi

    # Banner version mismatch indicators (old version string on new OS)
    # This is a heuristic — real check needs OS context from discovery
    if [[ "$banner" =~ OpenSSH_[0-9] ]]; then
        local ssh_version
        ssh_version=$(echo "$banner" | grep -oP 'OpenSSH_\K[0-9]+' || true)
        if [ -n "$ssh_version" ] && [ "$ssh_version" -lt 7 ] 2>/dev/null; then
            confidence=$((confidence + 15))
            flags+=("very old SSH version ($banner) — possible emulated service")
        fi
    fi

    [ "$confidence" -gt 100 ] && confidence=100
    local verdict
    verdict=$(_classify "$confidence")
    _result_json "$verdict" "$confidence" "${flags[@]}"
}

# ---------------------------------------------------------------------------
# 6. Batch credential check (reads JSON array from stdin)
# ---------------------------------------------------------------------------
# Usage: echo '[{"type":"aws_key","value":"AKIA...","metadata":{...}}, ...]' | honeytoken_check_batch
honeytoken_check_batch() {
    if ! command -v jq &>/dev/null; then
        echo '{"error":"jq required for batch mode"}'
        return 1
    fi

    local input
    input=$(cat)
    local count
    count=$(echo "$input" | jq 'length' 2>/dev/null || echo 0)

    echo "["
    local i=0
    while [ "$i" -lt "$count" ]; do
        local entry cred_type value metadata
        entry=$(echo "$input" | jq ".[$i]" 2>/dev/null)
        cred_type=$(echo "$entry" | jq -r '.type // "generic"' 2>/dev/null)
        value=$(echo "$entry" | jq -r '.value // empty' 2>/dev/null)
        metadata=$(echo "$entry" | jq '.metadata // {}' 2>/dev/null)

        if [ "$i" -gt 0 ]; then
            echo ","
        fi

        local result
        result=$(honeytoken_check_credential "$cred_type" "$value" "$metadata")
        # Merge original entry info into result
        echo "$result" | jq --arg type "$cred_type" --arg val "${value:0:20}..." '. + {"checked_type": $type, "value_prefix": $val}'

        i=$((i + 1))
    done
    echo "]"
}

# ---------------------------------------------------------------------------
# CLI interface (for direct invocation and testing)
# ---------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-help}" in
        credential)
            honeytoken_check_credential "${2:-}" "${3:-}" "${4:-{}}"
            ;;
        file)
            honeytoken_check_file "${2:-}" "${3:-{}}"
            ;;
        dns)
            honeytoken_check_dns "${2:-}"
            ;;
        ad-account)
            honeytoken_check_ad_account "${2:-{}}"
            ;;
        service)
            honeytoken_check_service "${2:-{}}"
            ;;
        batch)
            honeytoken_check_batch
            ;;
        help|*)
            echo "Usage: honeytoken-detect.sh <command> [args...]"
            echo ""
            echo "Commands:"
            echo "  credential <type> <value> [metadata_json]"
            echo "  file <path> [metadata_json]"
            echo "  dns <domain>"
            echo "  ad-account <metadata_json>"
            echo "  service <metadata_json>"
            echo "  batch  (reads JSON array from stdin)"
            echo ""
            echo "Types: aws_key, api_token, password, hash, ssh_key, generic"
            echo "Output: JSON {verdict, confidence, flags}"
            ;;
    esac
fi
