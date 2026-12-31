# Progress

The order is by what a playable, compatible server needs next. "Done" means checked against Luanti 5.18.1.

- [x] Noise, random generators: bit-identical, unit tests with values from the original code
- [x] v7 map generator: identical in four test regions, 9.6–16 times faster per thread
- [x] Generators flat, v5, carpathian, valleys, fractal, and floatlands of v7: identical in a world each, heights where
  players start included, 10–15.5 times faster per thread
- [x] Generator v6, which has its own caves, mud, grass and trees: identical in six worlds with different flags, places and
  games. In the original its trees come from a generator seeded with the time, so they are compared with a build that seeds
  it per chunk. minetest_game registers other ores and decorations for v6; those definitions are the same too.
  5.3 to 10.5 times faster per thread
  - [ ] Make it 10 times faster. A quarter of its time goes to laying the ground and noting where mud is, a sixth each to
    ores and to looking at every node before there is grass. Tried and dropped, because they gained nothing: laying rows
    of one node at once, leaving marks alone that the chunk before had too, choosing the places of many ores first
- [x] Light around lamps that other light reaches, such as glowing plants, and where a new chunk meets the light of old ones.
  No comparison world has such lamps, and five cases were wrong for all generators. Now a test holds the light against a port
  of the original in 194 random boxes, and 8,400 more agreed in a longer run. Boxes in which the order of the original's work
  decides are lit by that port itself, which takes longer
- [x] Generate chunks on all cores: chunks that touch never at the same time, so the result is what one thread makes
- [x] LuaJIT inside Blood, calling the engine through `ffi`, with Luanti's mod security
- [x] Luanti's `builtin` and two games load: 43,589 values of their definitions are the same as in Luanti
- [x] Item stacks, inventories, crafting, tools, settings, schematics, JSON, colours, checked by calling them in both servers
- [x] The world as mods see it: nodes, light after every change, metadata, timers, searches, VoxelManip, noise and random
  numbers
- [x] Entities, dropped items, collisions, attachments, active blocks and node timers: 260 entities on an obstacle course
  are in the same place to the last bit for 45 steps
- [x] Raycasts, node boxes, path finding, placing and saving schematics, growing trees, ores and decorations on a
  VoxelManip, climate, AreaStore, translations (.tr, .po, .mo)
- [x] Lua states of their own for async jobs and scripts of the map generator, and values shared between them. With the
  four lines above, 40,699 calls give Luanti's results
- [x] devtest's unit tests that need no player pass. Left out: `lint_json_files`, which checks files of the main menu
- [x] The map's own settings (`map_meta.txt`), also when mods change them
- [x] Mod storage on disk: each server reads what the other wrote
- [x] Block format 29, zstd, `map.sqlite`: every block of the four reference worlds is unchanged after bluanti rewrites it
- [x] The real Luanti runs on worlds bluanti saved: blocks, players, accounts, mod storage, times. Second half of
  `./dev wire` and `./dev play`
- [x] Time loading and saving on both sides (`./dev reload`). Loading took bluanti 44 us per block and takes 9.0, Luanti 86:
  eight threads read and unpack what is wanted soon (`ahead.blood`), each with a queue of its own. They also ask which blocks
  the file has, count nodes and note where liquids end, so that the server's thread hardly touches the nodes. That
  thread sets the pace now
- [x] The SQLite package read the whole map when it was opened, and again before the first change. With 134 MB that took
  0.2 s and at least 0.5 s, and more the larger the world is. It trusts the file now, like SQLite does. Backups are still checked
- [x] Save in the background (`keeper.blood`): the server only copies changed blocks, 2 us each, and a thread packs and
  writes them, 2000 in a transaction. While it has the file, requests that need it wait. With 1600 chunks generated in a
  row the longest step went from 3.4 s to 0.16 s
- [x] Unload blocks nobody needs, and give the memory back to the system
- [x] Network: reliable UDP, login (SRP), definitions, media, block sending. A test client logs in, gets the world and
  chats
- [x] Network: a client that joins, chats and looks around gets the same messages from Luanti and from here, blocks
  included, when both start from a world that Luanti saved
- [x] Network: the same while it digs, places, moves items, crafts, cooks and uses forms (`./dev play`)
- [x] Network: fighting, particles, mod channels, attached objects, several players at once (`./dev meet`)
- [x] Network: when four or more things changed in a step, players further than 5 nodes away get whole blocks instead of
  single nodes. What counts, and who hears what in which order, is as in Luanti, message by message (`./dev burst`).
  Different on purpose: Luanti sends most blocks twice that were just loaded or generated, bluanti sends them once
- [x] The official client joins, walks, digs, places and opens its inventory (`./dev client`)
- [x] Active and loading block modifiers, liquids, falling nodes: about 27,000 lines of what happens, step by step, are the same
- [x] Load test against Luanti: players, blocks per second, step time, memory (`./dev load`)
- [x] Choosing blocks for clients: what was found out about a place is remembered until something changes, and rays are
  followed eight at a time. The search costs a fifth of the processor time it took before, and its choices are the same as
  those of Luanti's method, step by step
- [x] Many datagrams in one system call (`mailbag.blood`, `native/post.c`), rounds at least 1 ms apart, and more room for
  what waits. The network's thread needs less than half of the time it took, and no answers of clients get lost. Before,
  the system dropped 800 of them a second with 80 players
- [x] A block keeps the form in which clients get it until something changes. With 80 players, 92% of the blocks that were
  packed had been packed before without any change since
- [x] Players are saved by what changed about them. Writing all slots of 80 players stopped the server for 0.2 s every five
  seconds. `./dev meet` compares the tables with those that Luanti wrote after the same play
- [x] Lua's calls no longer copy the whole world structure (5.8 KB) in and out of its box
- [x] The search for visible blocks again: what is remembered has the order of the search and moves along with the player,
  a block that comes into memory uncovers nothing, the table of solid nodes stays valid until a block changes, and the last
  rays to a block's corners are followed eight steps at a time. A third less time than before, with the same choices
- [x] Who knows which player is only worked out when that can have changed, and positions of players are written once for
  all clients. With 480 players the server's thread has a third less to do
- [x] The network's thread listens between portions of what it sends. With 480 players the system dropped thousands of
  answers a second before, now none
- [x] The network's thread takes what comes in a few milliseconds at once when there are many clients, and is only woken for
  something to send
- [ ] Many players: 4.5 to 4.9 times less processor time than Luanti, and room for six to eight times as many. With 80 players
  about a third is the network's thread, nearly all of it inside the system. Of the rest, two fifths are the search for
  visible blocks and a quarter is Lua
  - Tried and dropped: finding out how far a player can move until a hidden block has to be looked at again, from how deep
    the nodes on the rays lie in the ground. Half of the answers hold for four nodes. But the search only comes back to a
    place every two seconds or so, when a walking player is further away than that, so it cost more than it saved
- [x] Deployment (`tools/deploy`): systemd services that start again after a crash or a hang, access to their own files
  only, backups while the server runs, restoring, updating and going back. `./dev service` tries it all
- [x] Generating goes on while blocks are being saved: `ledger.blood` knows which blocks the file has. Other threads read
  blocks where they are instead of getting copies (`lend.blood`). 1156 chunks with 8 threads took 9.2 s and take 3.7 s
- [x] Blocks around a chunk that stay as they were are neither copied back nor saved nor sent again
- [x] `emerge_area` says of one block of each chunk that it was generated, like Luanti, also with several threads
- [ ] Generator with many threads: 6.7 to 7.5 times faster than Luanti with 4 to 14 threads, 4 times when saving sets the pace.
  Writing a block takes the SQLite package 20 us, spread over all of its functions; the original needs 7 to 12.
  A thread spends 7.5 of 12 ms per chunk on generating
  - Threads get memory for new blocks in larger steps (`Lending.stock_up`), which halved the time in the system: 5 to 7%
    faster with 8 to 14 threads
  - Tried and dropped: another allocator, one arena, huge pages, reusing the memory of blocks that left, larger batches.
    None made it faster
- [x] A build that is tuned for what a server does (`./dev tuned`, `tools/tune.sh`): generator 2 to 14% faster, 3% less
  processor time with 80 players. It passes the same comparisons
- [x] Helpers that read blocks get at least 16 each. With ten players the many small shares cost more than they saved:
  0.095 cores, now 0.078
- [x] Fractals: 16 points at once, 3 to 7% off their terrain. A group of 16 takes about 8 of 11 steps, so stopping
  earlier has little left to give
- [ ] Further speedups until measurements show none are left. Paused on 2026-12-31 at a good point, so nothing here proves
  that there are none. Next would be v6, then the search for visible blocks and the memory that blocks take
