#!/bin/bash

DOCKER_LOGIN_ATTEMPTS=5

function login_docker_registry() {
  local registry="$1" username="$2" password="$3"
  local attempt output reason delay

  info "Logging in to ${registry}..."
  for (( attempt = 1; ; attempt++ )); do
    if output="$(printf '%s\n' "$password" | docker login "$registry" --username "$username" --password-stdin 2>&1)"; then
      info "Logged in to ${registry}"
      return 0
    fi
    reason="$(tail -n 1 <<< "$output")"

    # Rejected credentials stay rejected, and repeating them can lock the account.
    if (( attempt >= DOCKER_LOGIN_ATTEMPTS )) || grep -qiE 'unauthorized|(incorrect|invalid) username' <<< "$output"; then
      error "Failed to log in to ${registry} after ${attempt} attempt(s): ${reason}"
      return 1
    fi

    delay=$(( 2 ** attempt ))
    info "Login to ${registry} failed (attempt ${attempt}/${DOCKER_LOGIN_ATTEMPTS}), retrying in ${delay}s: ${reason}"
    sleep "$delay"
  done
}

# Logs in to zero or more registries using numbered task params:
# DOCKER_LOGIN_1_REGISTRY / DOCKER_LOGIN_1_USERNAME / DOCKER_LOGIN_1_PASSWORD,
# DOCKER_LOGIN_2_REGISTRY / ... and so on, stopping at the first missing index.
# Works for both dockerd and the rootless podman-docker shim, since both
# implement `docker login`.
function login_docker_registries() {
  local i=1
  local registry_var username_var password_var registry username

  while true; do
    registry_var="DOCKER_LOGIN_${i}_REGISTRY"
    username_var="DOCKER_LOGIN_${i}_USERNAME"
    password_var="DOCKER_LOGIN_${i}_PASSWORD"
    registry="${!registry_var:-}"

    [[ -n "$registry" ]] || break

    username="${!username_var:-}"

    login_docker_registry "$registry" "$username" "${!password_var:-}" || return 1

    i=$((i + 1))
  done
}

register_initialize_callback login_docker_registries
