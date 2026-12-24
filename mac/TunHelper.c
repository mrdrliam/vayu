// One-shot macOS adapter setup. No Xray, Flutter, subscription parsing,
// configuration files, shell commands or persistent daemon in this binary.
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <sys/kern_control.h>
#include <sys/sys_domain.h>
#include <sys/stat.h>
#include <net/if.h>
#include <net/if_utun.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <netinet6/in6_var.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

extern int vayu_dial(const char *, uid_t, pid_t);
extern int vayu_transfer(int, int);
extern int vayu_ready(int, int);

static int openTunnel(char *name) {
    struct ctl_info info = {0};
    strlcpy(info.ctl_name, UTUN_CONTROL_NAME, sizeof info.ctl_name);
    int fd = socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL);
    if (fd < 0 || ioctl(fd, CTLIOCGINFO, &info)) return -1;
    struct sockaddr_ctl a = {
        .sc_len = sizeof a, .sc_family = AF_SYSTEM, .ss_sysaddr = AF_SYS_CONTROL,
        .sc_id = info.ctl_id, .sc_unit = 0  // kernel chooses a new device
    };
    socklen_t n = IFNAMSIZ;
    if (connect(fd, (struct sockaddr *)&a, a.sc_len)
        || getsockopt(fd, SYSPROTO_CONTROL, UTUN_OPT_IFNAME, name, &n)
        || strncmp(name, "utun", 4) || !if_nametoindex(name)) return -1;
    return fd;
}

static struct sockaddr_in ipv4(const char *address) {
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET};
    inet_pton(AF_INET, address, &a.sin_addr);
    return a;
}

static int configure(const char *name) {
    int v4 = socket(AF_INET, SOCK_DGRAM, 0), v6 = socket(AF_INET6, SOCK_DGRAM, 0);
    if (v4 < 0 || v6 < 0) return -1;
    struct ifreq mtu = {0};
    strlcpy(mtu.ifr_name, name, IFNAMSIZ);
    mtu.ifr_mtu = 1500;
    if (ioctl(v4, SIOCSIFMTU, &mtu)) return -1;
    struct ifaliasreq a = {0};
    strlcpy(a.ifra_name, name, IFNAMSIZ);
    struct sockaddr_in me = ipv4("198.18.77.2"), peer = ipv4("198.18.77.1");
    struct sockaddr_in mask = ipv4("255.255.255.252");
    memcpy(&a.ifra_addr, &me, sizeof me);
    memcpy(&a.ifra_broadaddr, &peer, sizeof peer);
    memcpy(&a.ifra_mask, &mask, sizeof mask);
    if (ioctl(v4, SIOCAIFADDR, &a)) return -1;
    struct in6_aliasreq b = {0};
    strlcpy(b.ifra_name, name, IFNAMSIZ);
    b.ifra_addr.sin6_len = b.ifra_prefixmask.sin6_len = sizeof(struct sockaddr_in6);
    b.ifra_addr.sin6_family = b.ifra_prefixmask.sin6_family = AF_INET6;
    inet_pton(AF_INET6, "fd76:6179:7500::2", &b.ifra_addr.sin6_addr);
    memset(&b.ifra_prefixmask.sin6_addr, 255, 8);
    b.ifra_flags = IN6_IFF_NODAD;
    b.ifra_lifetime.ia6t_vltime = b.ifra_lifetime.ia6t_pltime = UINT32_MAX;
    if (ioctl(v6, SIOCAIFADDR_IN6, &b)) return -1;
    if (ioctl(v4, SIOCGIFFLAGS, &mtu)) return -1;
    mtu.ifr_flags |= IFF_UP;
    int result = ioctl(v4, SIOCSIFFLAGS, &mtu);
    close(v4); close(v6);
    return result;
}

// Split the Internet routes into more specific prefixes, leaving the
// existing defaults in place. Each new route is bound to this new interface.
// Never replace an existing route. The kernel detaches the routes on the
// last close of utun, including on early failure or abrupt termination.
struct routeRequest {
    struct rt_msghdr header;
    unsigned char payload[192];
};

static void appendAddr(struct routeRequest *r, const void *addr, size_t size) {
    memcpy((unsigned char *)r + r->header.rtm_msglen, addr, size);
    r->header.rtm_msglen += (size + 3u) & ~3u;
}

static void buildRoute(struct routeRequest *r, unsigned index, int v6, int bit) {
    memset(r, 0, sizeof *r);
    struct rt_msghdr *h = &r->header;
    h->rtm_version = RTM_VERSION;
    h->rtm_msglen = sizeof *h;
    h->rtm_type = RTM_ADD;
    h->rtm_flags = RTF_UP | RTF_STATIC;
    h->rtm_index = (unsigned short)index;
    h->rtm_seq = 1 + bit + 8 * v6;
    h->rtm_addrs = RTA_DST | RTA_GATEWAY | RTA_NETMASK | RTA_IFP;
    struct sockaddr_dl link = {.sdl_len = sizeof link, .sdl_family = AF_LINK,
                               .sdl_index = (unsigned short)index};
    if (v6) {
        struct sockaddr_in6 dst = {.sin6_len = sizeof dst, .sin6_family = AF_INET6};
        struct sockaddr_in6 mask = dst;
        dst.sin6_addr.s6_addr[0] = (unsigned char)(1u << bit);
        mask.sin6_addr.s6_addr[0] = (unsigned char)(255u << bit);
        appendAddr(r, &dst, sizeof dst);
        appendAddr(r, &link, sizeof link);
        appendAddr(r, &mask, sizeof mask);
    } else {
        struct sockaddr_in dst = ipv4("0.0.0.0"), mask = dst;
        struct sockaddr_in gateway = ipv4("198.18.77.1");
        dst.sin_addr.s_addr = htonl(1u << (bit + 24));
        mask.sin_addr.s_addr = htonl(255u << (bit + 24));
        h->rtm_flags |= RTF_GATEWAY;
        appendAddr(r, &dst, sizeof dst);
        appendAddr(r, &gateway, sizeof gateway);
        appendAddr(r, &mask, sizeof mask);
    }
    appendAddr(r, &link, sizeof link);
}

static int activate(unsigned index) {
    if (!index || index > USHRT_MAX) return -1;
    int s = socket(PF_ROUTE, SOCK_RAW, 0);
    if (s < 0) return -1;
    int off = 0;
    setsockopt(s, SOL_SOCKET, SO_USELOOPBACK, &off, sizeof off);
    for (int v6 = 0; v6 <= 1; ++v6) {
        for (int bit = 0; bit < 8; ++bit) {
            struct routeRequest msg;
            buildRoute(&msg, index, v6, bit);
            ssize_t len = msg.header.rtm_msglen;
            if (write(s, &msg, len) != len) { close(s); return -1; }
        }
    }
    close(s);
    return 0;
}

#ifndef VAYU_TEST
int main(int argc, char **argv) {
    if (argc != 4 || geteuid() != 0) return 1;
    uid_t uid = (uid_t)atoi(argv[2]);
    pid_t pid = (pid_t)atoi(argv[3]);
    if (!uid || pid < 2) return 2;
    alarm(25);
    int channel = vayu_dial(argv[1], uid, pid);
    if (channel < 0) return 3;
    char name[IFNAMSIZ] = {0};
    int tun = openTunnel(name);
    if (tun < 0 || configure(name) != 0) return 4;
    if (vayu_transfer(channel, tun) != 0 || !vayu_ready(channel, 0)) return 5;
    if (activate(if_nametoindex(name)) != 0) return 6;
    if (!vayu_ready(channel, 1)) return 7;
    close(tun);
    close(channel);
    return 0;
}
#endif
