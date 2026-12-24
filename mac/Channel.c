// One private Unix-domain connection per attempt. No profile or key crosses
// this channel. It carries a single descriptor and a two-byte ready handshake.
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <poll.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>

static int endpoint(const char *path, int server) {
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    if (strlcpy(a.sun_path, path, sizeof a.sun_path) >= sizeof a.sun_path) return -1;
    a.sun_len = SUN_LEN(&a);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int ok = server ? bind(fd, (struct sockaddr *)&a, a.sun_len)
                    : connect(fd, (struct sockaddr *)&a, a.sun_len);
    if (ok < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) { close(fd); return -1; }
    return fd;
}

static int readable(int fd, int ms) {
    struct pollfd p = {.fd = fd, .events = POLLIN};
    int n;
    do { n = poll(&p, 1, ms); } while (n == -1 && errno == EINTR);
    return n > 0 && (p.revents & POLLIN);
}

static int verify(int fd, uid_t uid, pid_t pid) {
    int one = 1;
    uid_t u;
    gid_t g;
    pid_t peer;
    socklen_t len = sizeof peer;
    return !setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one)
        && !getpeereid(fd, &u, &g) && u == uid
        && (pid == 0 || (!getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &peer, &len) && peer == pid));
}

int vayu_listen(const char *path) {
    int fd = endpoint(path, 1);
    if (fd < 0) return -1;
    if (listen(fd, 1)) { close(fd); return -1; }
    return fd;
}

int vayu_accept(int server, int milliseconds) {
    if (!readable(server, milliseconds)) return -1;
    int client = accept(server, NULL, NULL);
    if (client < 0) return -1;
    if (!verify(client, 0, 0) || fcntl(client, F_SETFD, FD_CLOEXEC)) {
        close(client); return -1;
    }
    return client;
}

int vayu_dial(const char *path, uid_t uid, pid_t pid) {
    int fd = endpoint(path, 0);
    if (fd < 0) return -1;
    if (!verify(fd, uid, pid)) { close(fd); return -1; }
    return fd;
}

int vayu_transfer(int sock, int fd) {
    char byte = 'F';
    struct iovec io = {&byte, 1};
    union { struct cmsghdr align; char data[CMSG_SPACE(sizeof(int))]; } control = {0};
    struct msghdr m = {.msg_iov = &io, .msg_iovlen = 1, .msg_control = control.data,
                       .msg_controllen = sizeof control.data};
    struct cmsghdr *h = CMSG_FIRSTHDR(&m);
    if (fd >= 0) {
        h->cmsg_level = SOL_SOCKET;
        h->cmsg_type = SCM_RIGHTS;
        h->cmsg_len = CMSG_LEN(sizeof fd);
        memcpy(CMSG_DATA(h), &fd, sizeof fd);
        return sendmsg(sock, &m, 0) == 1 ? 0 : -1;
    }
    if (!readable(sock, 8000) || recvmsg(sock, &m, 0) != 1 || byte != 'F'
        || (m.msg_flags & MSG_CTRUNC) || !CMSG_FIRSTHDR(&m)
        || h->cmsg_type != SCM_RIGHTS || h->cmsg_level != SOL_SOCKET
        || h->cmsg_len != CMSG_LEN(sizeof fd)) return -1;
    memcpy(&fd, CMSG_DATA(h), sizeof fd);
    if (fcntl(fd, F_SETFD, FD_CLOEXEC)) { close(fd); return -1; }
    return fd;
}

int vayu_ready(int sock, int sender) {
    char b = 'R';
    if (sender) return send(sock, &b, 1, 0) == 1;
    return readable(sock, 10000) && recv(sock, &b, 1, 0) == 1 && b == 'R';
}
