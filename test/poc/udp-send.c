/* usage: udp-send PORT SIZE   -- sends ONE UDP datagram of SIZE bytes (0 allowed) to 127.0.0.1:PORT.
 * Used by test/poc/libevent-evdns-run.sh (bash /dev/udp cannot send an empty datagram). */
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: %s PORT SIZE\n", argv[0]); return 2; }
    size_t n = (size_t)atoi(argv[2]);
    char *buf = calloc(n ? n : 1, 1);
    memset(buf, 0x41, n);
    struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons(atoi(argv[1])) };
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0 || sendto(fd, buf, n, 0, (struct sockaddr *)&sa, sizeof sa) != (ssize_t)n) { perror("sendto"); return 1; }
    return 0;
}
