/* Many datagrams in one system call, for the thread that owns the socket (post.blood). The structs are declared again in
   mailbag.blood. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <endian.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>

#ifndef SOL_UDP
#define SOL_UDP 17
#endif
#ifndef UDP_SEGMENT
#define UDP_SEGMENT 103
#endif

#define BATCH 64

/* An address. The number of an IPv4 address is in `low`. */
struct stamp { uint64_t high, low; uint32_t scope; uint16_t port, kind; };
/* Datagrams to one address, all of `step` bytes except that the last may be shorter. */
struct parcel { struct stamp to; uint64_t from; uint32_t size, step; };
struct arrival { struct stamp from; uint32_t size, spare; };

union place { struct sockaddr any; struct sockaddr_in v4; struct sockaddr_in6 v6; };
union note { struct cmsghdr head; char room[CMSG_SPACE(sizeof(uint16_t))]; };

static socklen_t write_place(union place *p, const struct stamp *s) {
	memset(p, 0, sizeof *p);
	if (s->kind == 4) {
		p->v4.sin_family = AF_INET;
		p->v4.sin_port = htons(s->port);
		p->v4.sin_addr.s_addr = htonl((uint32_t)s->low);
		return sizeof p->v4;
	}
	uint64_t both[2] = { htobe64(s->high), htobe64(s->low) };
	p->v6.sin6_family = AF_INET6;
	p->v6.sin6_port = htons(s->port);
	p->v6.sin6_scope_id = s->scope;
	memcpy(&p->v6.sin6_addr, both, sizeof both);
	return sizeof p->v6;
}

static struct stamp read_place(const union place *p) {
	struct stamp s = { 0 };
	if (p->any.sa_family == AF_INET) {
		s.kind = 4;
		s.port = ntohs(p->v4.sin_port);
		s.low = ntohl(p->v4.sin_addr.s_addr);
	} else if (p->any.sa_family == AF_INET6) {
		uint64_t both[2];
		memcpy(both, &p->v6.sin6_addr, sizeof both);
		s.kind = 6;
		s.port = ntohs(p->v6.sin6_port);
		s.scope = p->v6.sin6_scope_id;
		s.high = be64toh(both[0]);
		s.low = be64toh(both[1]);
	}
	return s;
}

/* Sends the parcels. What the system does not take counts as lost, and the transport repeats it later. Returns 1 when
   parcels of several datagrams do not work on the way to somebody, so that they had to be sent one by one; -1 when the
   parcels are not inside the bytes. */
int32_t lu_send_many(int32_t fd, const uint8_t *bytes, size_t n, const struct parcel *list, size_t count) {
	struct mmsghdr heads[BATCH];
	struct iovec parts[BATCH];
	union place to[BATCH];
	union note notes[BATCH];
	int32_t one_by_one = 0;
	/* How often to wait for a full buffer. */
	int patience = 3;
	for (size_t i = 0; i < count; i++)
		if (list[i].from > n || list[i].size > n - list[i].from || list[i].step == 0 || list[i].step > UINT16_MAX) return -1;
	for (size_t from = 0; from < count; from += BATCH) {
		unsigned now = count - from < BATCH ? (unsigned)(count - from) : BATCH, at = 0;
		const struct parcel *all = list + from;
		memset(heads, 0, now * sizeof heads[0]);
		for (unsigned i = 0; i < now; i++) {
			struct msghdr *h = &heads[i].msg_hdr;
			/* sendmmsg only reads what it points to. */
			parts[i] = (struct iovec){ .iov_base = (void *)(bytes + all[i].from), .iov_len = all[i].size };
			h->msg_name = &to[i];
			h->msg_namelen = write_place(&to[i], &all[i].to);
			h->msg_iov = &parts[i];
			h->msg_iovlen = 1;
			if (all[i].size <= all[i].step) continue;
			uint16_t step = (uint16_t)all[i].step;
			memset(&notes[i], 0, sizeof notes[i]);
			h->msg_control = &notes[i];
			h->msg_controllen = sizeof notes[i].room;
			struct cmsghdr *c = CMSG_FIRSTHDR(h);
			c->cmsg_level = SOL_UDP;
			c->cmsg_type = UDP_SEGMENT;
			c->cmsg_len = CMSG_LEN(sizeof step);
			memcpy(CMSG_DATA(c), &step, sizeof step);
		}
		while (at < now) {
			int done = sendmmsg(fd, heads + at, now - at, MSG_DONTWAIT | MSG_NOSIGNAL);
			if (done > 0) { at += (unsigned)done; continue; }
			if (errno == EINTR) continue;
			if ((errno == EAGAIN || errno == EWOULDBLOCK || errno == ENOBUFS) && patience > 0) {
				struct pollfd room = { .fd = fd, .events = POLLOUT };
				patience--;
				(void)poll(&room, 1, 2);
				continue;
			}
			if (all[at].size > all[at].step && errno != EAGAIN && errno != EWOULDBLOCK && errno != ENOBUFS) {
				/* Old kernels and some network cards cannot cut a parcel into datagrams. */
				for (uint32_t k = 0; k < all[at].size; k += all[at].step) {
					uint32_t left = all[at].size - k;
					if (sendto(fd, bytes + all[at].from + k, left < all[at].step ? left : all[at].step, MSG_DONTWAIT | MSG_NOSIGNAL, &to[at].any, heads[at].msg_hdr.msg_namelen) >= 0) one_by_one = 1;
				}
			}
			at++;
		}
	}
	return one_by_one;
}

/* Asks for as much room for datagrams that wait as the system allows (net.core.rmem_max and wmem_max). Without it, the
   answers of many clients to a burst get lost. The smaller room that there is otherwise works too. */
void lu_make_room(int32_t fd) {
	int wanted = 8 << 20;
	(void)setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &wanted, sizeof wanted);
	(void)setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &wanted, sizeof wanted);
}

/* Takes the datagrams that are there, at most `count` and 64. Each gets its share of `room`; one that is larger comes with
   size 0. Returns how many, or -1 when the socket reports an error, after which there may be more. */
int32_t lu_receive_many(int32_t fd, uint8_t *room, size_t n, struct arrival *list, size_t count) {
	struct mmsghdr heads[BATCH];
	struct iovec parts[BATCH];
	union place from[BATCH];
	if (count > BATCH) count = BATCH;
	if (count == 0) return 0;
	size_t share = n / count;
	memset(heads, 0, count * sizeof heads[0]);
	for (size_t i = 0; i < count; i++) {
		parts[i] = (struct iovec){ .iov_base = room + i * share, .iov_len = share };
		from[i].any.sa_family = AF_UNSPEC;
		heads[i].msg_hdr.msg_name = &from[i];
		heads[i].msg_hdr.msg_namelen = sizeof from[i];
		heads[i].msg_hdr.msg_iov = &parts[i];
		heads[i].msg_hdr.msg_iovlen = 1;
	}
	int got = recvmmsg(fd, heads, (unsigned)count, MSG_DONTWAIT, NULL);
	if (got < 0) return errno == EAGAIN || errno == EWOULDBLOCK ? 0 : -1;
	for (int i = 0; i < got; i++) {
		list[i].from = read_place(&from[i]);
		list[i].size = heads[i].msg_hdr.msg_flags & MSG_TRUNC ? 0 : heads[i].msg_len;
		list[i].spare = 0;
	}
	return got;
}
