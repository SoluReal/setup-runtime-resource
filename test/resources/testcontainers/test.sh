# Set by the resource only for the rootless variant; locally dockerd runs as root instead.
if [[ "${TESTCONTAINERS_ROOTLESS:-}" == "true" ]]; then
  echo "=== rootless sanity checks ==="
  id -un | assert_contains "runtime"
  [[ "$(id -u)" != "0" ]] || { echo "task should not run as root"; exit 1; }

  docker info | assert_contains "rootless: true"
  { : <> /dev/net/tun; } || { echo "/dev/net/tun can't be opened"; exit 1; }

  stat --format="%U" "${DOCKER_HOST#unix://}" | assert_contains "runtime"
  command -v dockerd && { echo "dockerd should not be installed in rootless mode"; exit 1; } || true
fi

echo "=== registry login retries and startup failure logging ==="
# Subshells with a fake docker: a real registry can't be made to time out on demand.
login_with_fake_docker() (
  export DOCKER_LOGIN_1_REGISTRY=registry.test DOCKER_LOGIN_1_USERNAME=user DOCKER_LOGIN_1_PASSWORD=secret
  unset DOCKER_LOGIN_2_REGISTRY
  attempts="$(mktemp)"
  sleep() { :; }
  docker() {
    [[ "$(cat)" == "secret" ]] || { echo "password missing on stdin"; return 1; }
    echo x >> "$attempts"
    (( $(wc -l < "$attempts") >= SUCCEED_ON )) || { echo "Error: $LOGIN_ERROR" >&2; return 1; }
  }
  login_docker_registries 2>&1 || echo "login status=failed"
  echo "attempts=$(wc -l < "$attempts" | tr -d ' ')"
)

output="$(SUCCEED_ON=3 LOGIN_ERROR="TLS handshake timeout" login_with_fake_docker)"
echo "$output" | assert_contains "attempt 2/5"
echo "$output" | assert_contains "Logged in to registry.test"
echo "$output" | assert_contains "attempts=3"
echo "$output" | assert_not_contains "status=failed"

output="$(SUCCEED_ON=99 LOGIN_ERROR="TLS handshake timeout" login_with_fake_docker)"
echo "$output" | assert_contains "Failed to log in to registry.test after 5 attempt(s): Error: TLS handshake timeout"
echo "$output" | assert_contains "status=failed"

output="$(SUCCEED_ON=99 LOGIN_ERROR="invalid username/password" login_with_fake_docker)"
echo "$output" | assert_contains "attempts=1"
echo "$output" | assert_contains "status=failed"

# In the background: `set -e` is ignored in a command followed by `||`, and startup steps rely on it.
startup_log="$(mktemp)"
(
  set -e
  failing_step() { false; echo "continued after an error"; }
  passing_step() { :; }
  INITIALIZE_CALLBACKS=(passing_step failing_step)
  run_initialize_callbacks
  echo "task script ran"
) > "$startup_log" 2>&1 &
startup_status=0
wait "$!" || startup_status=$?
[[ "$startup_status" == 1 ]] || { echo "startup should fail with 1, got $startup_status"; exit 1; }
assert_contains "Startup step(s) failed: failing_step." < "$startup_log"
assert_not_contains "continued after an error" < "$startup_log"
assert_not_contains "task script ran" < "$startup_log"

output="$(
  docker() { echo "Copying blob 123" >&2; }
  load_cached_image /dev/null 2>&1
  docker() { echo "Copying blob 123" >&2; echo "Error: unexpected EOF" >&2; return 1; }
  load_cached_image "$(mktemp)" 2>&1
)"
echo "$output" | assert_not_contains "Copying blob"
echo "$output" | assert_contains "discarding it: Error: unexpected EOF"

echo "=== docker build and run ==="
cd "$(mktemp -d)"
echo "FROM alpine" > Dockerfile
docker build -t runtime-test .

docker run -d --name nginx-server -p 8080:80 docker.io/nginx
sleep 5
docker stop nginx-server

docker run -d --name nginx-server-old -p 8080:80 docker.io/nginx:1.28.0
sleep 5
docker stop nginx-server-old

echo "=== fetching a real Spring Boot + Testcontainers project ==="
cd "$(mktemp -d)"
curl -fsSL -o starter.tgz \
  "https://start.spring.io/starter.tgz?type=gradle-project-kotlin&language=kotlin&platformVersion=4.1.0&packaging=jar&configurationFileFormat=properties&javaVersion=21&groupId=com.example&artifactId=demo&packageName=com.example.demo&dependencies=testcontainers"
mkdir -p demo
tar xzf starter.tgz -C demo --warning=no-unknown-keyword
cd demo

cat > src/test/kotlin/com/example/demo/RedisContainerTest.kt <<'KOTLIN'
package com.example.demo

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.testcontainers.containers.GenericContainer
import org.testcontainers.containers.wait.strategy.Wait
import org.testcontainers.junit.jupiter.Container
import org.testcontainers.junit.jupiter.Testcontainers
import java.net.Socket

@Testcontainers
class RedisContainerTest {

    companion object {
        @Container
        @JvmStatic
        val redis: GenericContainer<*> = GenericContainer("redis:7-alpine")
            .withExposedPorts(6379)
            .waitingFor(Wait.forListeningPort())
    }

    @Test
    fun `redis container starts and answers PING`() {
        assertTrue(redis.isRunning)

        Socket(redis.host, redis.getMappedPort(6379)).use { socket ->
            socket.getOutputStream().write("PING\r\n".toByteArray())
            socket.getOutputStream().flush()

            val reply = socket.getInputStream()
                .readNBytes(7)
                .toString(Charsets.UTF_8)

            assertEquals("+PONG\r\n", reply)
        }
    }
}
KOTLIN

echo "=== running the test suite ==="
./gradlew clean test --rerun --info
