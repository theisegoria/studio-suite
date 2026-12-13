/* Drain precisely the expected range through the unmodified public C99 receiver.
   Reopening also checks that acknowledgements survive the next publication. */
#include "studiolink.h"

int observe(const char *directory, uint64_t first, uint64_t last) {
    sl_link *reader = sl_open(directory, NULL);
    if (!reader) return 1;
    int result = 0;
    sl_ticket ticket;
    for (uint64_t seq = first; seq <= last; ++seq) {
        if (sl_poll(reader, &ticket) != SL_READY || ticket.seq != seq ||
            sl_asset_fd(reader) < 0 || !sl_ack(reader, seq, "applied", "verified")) {
            result = 2;
            break;
        }
    }
    if (!result && sl_poll(reader, &ticket) != SL_IDLE) result = 3;
    sl_close(reader);
    return result;
}
