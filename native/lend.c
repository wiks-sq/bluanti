/* Reading the nodes of a block while the server's thread may be changing them (see lend.blood). What comes out can be a
   mix of old and new then, so whoever reads has to find out afterwards whether the block changed, and must do nothing
   with the copy before that except work that can be thrown away. The memory itself stays where it is: a block that is
   lent does not leave the map. */
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>

uint64_t lu_lend(const uint8_t *p, size_t n) { (void)n; return (uintptr_t)p; }

/* `n` is a multiple of 8, and so are the addresses. Whole words, so that no node is ever half old and half new. */
static void read_words(uint64_t from, void *to, size_t n) {
	const uint64_t *a = (const uint64_t *)(uintptr_t)from; uint64_t *b = to;
	for (size_t i = 0; i < n / 8; i++) b[i] = __atomic_load_n(&a[i], __ATOMIC_RELAXED);
}

/* Returns 0 without reading when something is not as large as the nodes of a block. */
int32_t lu_read_lent(uint64_t ids, uint64_t light, uint64_t param2, uint16_t *to_ids, size_t n1, uint8_t *to_light, size_t n2, uint8_t *to_param2, size_t n3) {
	if (n1 != 4096 || n2 != 4096 || n3 != 4096 || !ids || !light || !param2 || (ids | light | param2) & 7) return 0;
	read_words(ids, to_ids, 8192); read_words(light, to_light, 4096); read_words(param2, to_param2, 4096);
	return 1;
}

/* Lets the thread that calls it allocate about `n` bytes in small pieces without asking the system for each. In glibc,
   memory of every thread but the first grows by what one allocation needs, and each time all threads have to wait.
   In steps below the size from which memory is mapped on its own. What was made ready stays with the thread. */
void lu_stock_up(size_t n) {
	enum { STEP = 120000, MOST = 64 };
	void *held[MOST]; size_t k = 0;
	while (k < MOST && k * STEP < n && (held[k] = malloc(STEP))) k++;
	while (k > 0) free(held[--k]);
}
