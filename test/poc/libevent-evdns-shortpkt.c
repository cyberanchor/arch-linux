/* Crash PoC for an upstream libevent bug report: a UDP datagram shorter than
 * a DNS header sent to an evdns server port (as used by Tor's DNSPort) segfaults
 * libevent's evdns server request-parse path. Links ONLY libevent, no Tor. */
#include <event2/event.h>
#include <event2/dns.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void cb(struct evdns_server_request *r, void *a) {
    (void)a;
    evdns_server_request_respond(r, 0);
}

int main(int argc, char **argv) {
    int port = 5353;
    if (argc > 1) port = atoi(argv[1]);

    struct event_base *b = event_base_new();
    if (!b) { fprintf(stderr, "event_base_new failed\n"); return 1; }

    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) { perror("socket"); return 1; }

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("bind"); return 1; }

    struct evdns_server_port *p =
        evdns_add_server_port_with_base(b, fd, 0, cb, NULL);
    if (!p) { fprintf(stderr, "evdns_add_server_port_with_base failed\n"); return 1; }

    fprintf(stderr, "listening on 127.0.0.1:%d (pid %d)\n", port, getpid());
    event_base_dispatch(b);
    return 0;
}
