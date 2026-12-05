#pragma once

/* Call from NimBLE sync_cb, after its privacy startup and before advertising. */
void vice_bond_store_on_sync(void);
