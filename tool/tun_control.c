// Unprivileged test for the command channel and route messages. This test
// never opens a network adapter and never writes to a routing socket.
#define VAYU_TEST
#include "../mac/TunHelper.c"
#include "../mac/Channel.c"
#include <assert.h>
#include <stdio.h>
#include <sys/wait.h>

int main(void) {
    for (int v6 = 0; v6 <= 1; ++v6) {
        int coverage[256] = {0};
        for (int bit = 0; bit < 8; ++bit) {
            struct routeRequest m;
            buildRoute(&m, 31, v6, bit);
            assert(m.header.rtm_type == RTM_ADD && m.header.rtm_index == 31);
            assert(m.header.rtm_msglen <= sizeof m);
            unsigned char *data = (unsigned char *)&m + sizeof m.header;
            int offset = v6 ? 8 : 4;
            int dst = data[offset];
            data += (data[0] + 3) & ~3;
            data += (data[0] + 3) & ~3;
            int mask = data[offset];
            for (int i = 0; i < 256; ++i) if ((i & mask) == dst) ++coverage[i];
        }
        assert(!coverage[0]);
        for (int i = 1; i < 256; ++i) assert(coverage[i] == 1);
    }
    char dir[] = "/private/tmp/vayu-test-XXXXXX";
    assert(mkdtemp(dir));
    char path[100];
    snprintf(path, sizeof path, "%s/control", dir);
    int server = vayu_listen(path);
    assert(server >= 0);
    pid_t parent = getpid(), child = fork();
    assert(child >= 0);
    if (child == 0) {
        close(server);
        int ctrl = vayu_dial(path, getuid(), parent);
        assert(ctrl >= 0);
        int pair[2];
        assert(!socketpair(AF_UNIX, SOCK_DGRAM, 0, pair));
        assert(!vayu_transfer(ctrl, pair[1]));
        close(pair[1]);
        assert(vayu_ready(ctrl, 0));
        assert(write(pair[0], "pkt", 3) == 3);
        assert(vayu_ready(ctrl, 1));
        close(pair[0]); close(ctrl);
        _exit(0);
    }
    assert(readable(server, 3000));
    int ctrl = accept(server, NULL, NULL);
    assert(ctrl >= 0 && verify(ctrl, getuid(), child));
    assert(!verify(ctrl, getuid(), parent));
    int tunnel = vayu_transfer(ctrl, -1);
    assert(tunnel >= 0 && (fcntl(tunnel, F_GETFD) & FD_CLOEXEC));
    assert(vayu_ready(ctrl, 1) && vayu_ready(ctrl, 0));
    char bytes[4] = {0};
    assert(read(tunnel, bytes, sizeof bytes) == 3 && !strcmp(bytes, "pkt"));
    close(tunnel); close(ctrl); close(server);
    unlink(path); rmdir(dir);
    int status;
    assert(waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0);
    puts("PASS local peer identity, descriptor transfer, handshake and dual-stack route coverage");
    return 0;
}
