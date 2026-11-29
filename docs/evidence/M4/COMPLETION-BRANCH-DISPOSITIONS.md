# Completion branch dispositions

Turn numbers index player input in the [766-input route](full-completion-route.json).
The [native and Racket evidence](FULL-COMPLETION.md) includes exact game
text and checkpoints. The thief-specific backlog has dispositions and
checkpoint references in [gameplay-branches.json](gameplay-branches.json).

| Inventory item | Disposition and evidence |
|---|---|
| Thief combat, death and stolen treasures | Gated native-backed thief victory, chalice and painting recovery. The painting had been deposited in the Treasure Room by the ROBBER demon before the thief died; on that route his bag was empty at his death (corrected 2026-11-29, independent review M6). The bag drop at death is gated separately by the thief bag-drop route since baseline v3. The hero's ordinary retreat and healing are part of the route. The thief's independent retreat, chance appearance, disarm, gifts or throws, and same-room theft are optional combat branches. |
| Case contents and accounting | Gated thief recovery compares removal, redeposit, and the duplicate refused. The full route deposits all 23 scored objects. |
| Multiple cure ticks and lamp pause | The full route waits for the hero's wounds to heal, diagnoses recovery, turns the lamp off during torch-lit travel, and uses it again when needed. The lamp burn-out scenario separately gates its terminal clock. Offscreen burn-out and movement after burn-out are avoidable. A positive ASTRENGTH reset is outside this completion route. |
| Hero unconsciousness and alternate death | Required runs include the native thief knock-out followed by death. Hero recovery after unconsciousness, third death, inventory scattering after carrying a scored treasure, a death in a vehicle, and the cyclops killing the hero are non-completion-critical. A death subtracts 10 points in JIGS-UP (`77rooms.mud`). P11 gates SAVE, actual grue death, resurrection and restoring the prior game. |
| Lower river | Full route 397–440 and native checkpoints at 400, 408, 418, 420, 423 and 440. The stick goes in the boat before boarding, the boat reaches RIVR4, the buoy supplies the emerald, the shovel exposes the statue at the fourth dig, and the rainbow permits passage to the pot. The barrel and the fatal falls are optional branches. |
| Reservoir and gas | Draining the dam permits the trunk and repeat crossings. Refilling would reverse the useful state. Safe lamp-only entry with the bracelet appears at 468–469. The existing gas scenario gates the fatal entry with flame. Lighting a flame inside and indirect-object omission at the machine switch are deferred. The correct machine command and the lit lower shaft are covered in the full route at 524–555. |
| Balloon and volcanic clocks | Full route 698–744 covers both landing ledges and ascent through VAIR3 and VAIR4. FUSIN, SAFIN, and LEDIN execute at 726, 731, and 739. Volcano View, guide burning out in flight, crash and the gnome escape route are unnecessary. VOLGNOME is scheduled when the untied balloon leaves without the hero (`77act2.mud`, RISE-AND-SHINE). GNOIN is scheduled when the gnome's object action responds. The 500-point route keeps its balloon and descends safely. |
| Bucket and sphere | BCKIN queues after filling the bucket at 578 and fires at 627, allowing descent. SPHIN queues at 600 and the robot cancels it at 601. Firing the poison clock kills the player and cannot occur in the death-free completion route (`77act3.mud`, SPHERE-FUNCTION). |
| End state | The December source scores and prints the rank at 500. The route captures 500, the exact case contents, and quit. A separate dungeon-master endgame belongs to later sources and is unreachable in this pin. The Tomb of the Unknown Implementer is reachable along the route after the scored Hades room. |
| Persistence | P13 covers three OS processes. A second 500-point run crosses two SAVE boundaries in three OS processes; the historical full MDL continuation capability stays in #204. |

More detailed branch coverage and evidence stays with the original per-prefix
scenarios. That protocol remains part of final acceptance. The two longer
completion routes add continuous exact transcript comparison and explicit
state checks at the relevant transitions.

## Individual dispositions from the original scenario notes

| Behaviour | Disposition | Evidence |
|---|---|---|
| Hero recovers from unconsciousness | Deferred as non-completion-critical | The native thief-fight gates the knock-out followed by death. The complete route uses earlier retreats to survive. |
| Valuable objects scattered by ROB-ADV | Deferred as non-completion-critical | The game finishes without invoking death. SCORE-UPD in JIGS-UP subtracts 10 on death. |
| More possessions than RANDOM-LIST rooms | Deferred as non-completion-critical | This is an alternate death inventory branch, with no effect on the death-free route. |
| Death in a vehicle | Deferred as non-completion-critical | The river and balloon stages survive, and the full transcript reaches DEATHS 0. |
| Third death | Deferred as non-completion-critical | JIGS-UP terminates after the earlier deaths. The native route has zero. |
| Cyclops kills the hero | Deferred as non-completion-critical | The player takes the ordinary spoken escape through the Strange Passage. |
| Lamp switched off to pause the clock | Verified by the full playthrough | Checkpoints 277, 286 and 681 span lamp deactivation after torch retrieval, extended torch travel, and later reactivation. LNTIN remains at CTICK 179 through turn 341. |
| Lamp counts down offscreen | Deferred as non-completion-critical | On this route the lamp is used or switched off. The lamp-burnout scenario gates countdown and expiry with the lamp present. |
| Move after the light burns out in darkness | Deferred as non-completion-critical | The route manages LNTIN to avoid that condition. |
| Several wounds heal across re-armed CURIN | Verified by the full playthrough | The native transcript and turns 53–210 show wounds and healing through ordinary retreat and WAIT. The focused cure-recovery gate covers the timer fields. |
| Positive ASTRENGTH resets to zero | Deferred as non-completion-critical | The successful route uses ordinary healing without a positive bonus. |
| Reservoir refills | Deferred as non-completion-critical | LOW-TIDE permits the trunk and later crossing. The route leaves the sluice open. |
| Barrel and fatal falls | Deferred as non-completion-critical | At input 409 the hero takes the beach exit and then walks to the falls and rainbow on land. |
| Player lights a flame inside the Gas Room | Deferred as non-completion-critical | The successful path uses the lamp. The separate gas regression gates the consequence of walking in with an active flame. |
| Machine switch with no indirect object | Deferred as non-completion-critical | Input 532 uses the screwdriver; the omitted-argument probe from #196 is outside the required route. |
| VAIR3, VAIR4 and upper landing | Verified by the full playthrough | The native outputs during inputs 713–717 show the ascent and landing; checkpoint 717 is on LEDG4. |
| Volcano View | Deferred as non-completion-critical | The successful route needs the two landable ledges. |
| Unoccupied balloon crash and VLGIN firing | Deferred as non-completion-critical | The alternate volcano-gnome probe below compares both events. The full route retains the balloon and lands safely. |
| Balloon fuel exhausts while the balloon is in the air | Deferred as non-completion-critical | BRNIN is queued on the route and still pending when the hero lands. |
| GNOIN firing and gnome departure | Deferred as non-completion-critical | Compared in the alternate volcano-gnome probe below. |
| Payment to the gnome and the escape door | Deferred as non-completion-critical | The player reboards and descends after recovering the scored crown. A gnome transaction is unnecessary. |
| SPHIN firing and death by poison | Deferred as non-completion-critical | Compared in the alternate sphere-poison probe below. The successful robot rescue has the pending clock disabled. |
| Several treasures in the case and removing a treasure | Verified by a gated native-backed scenario | The thief-recovery check reaches several treasures and checks 116 → 109 → 116 → 116. The full route checks all 23 final case IDs. |

## Alternate-clock probes

The pinned native engine exited 0 for each of the following routes from
a disposable copy. The unwrapped game output matched the diagnostic twin
and the Racket public CLI output from the game banner onward. The initial
clock was 250776000 UTC. Inputs below extend the named prefix directly.

| Route | Added input lines after the prefix | Result and SHA-256 of the game text |
|---|---|---|
| Sphere poison, first 600 lines | `wait`, `wait`, `wait`, `n` | SPHIN fires, the hero refuses resurrection, quit at 358/500. 60,918 bytes, `6deced972d8a93ec6833b9d64e0702e0502f93a0a453a66c8aa1d9ce4772bbbe`. |
| Volcano gnome, first 706 lines | `untie braided wire`, `wait`, `wait`, `wait`, `look`, `examine gnome`, `wait`, `wait`, `look`, `examine gnome`, `wait`, `wait`, `look`, `quit`, `y` | The balloon flies off and crashes, VLGIN brings the gnome, and GNOIN dismisses him. Quit at 429/500. 74,427 bytes, `1cb5346091e85afb91bf6f7f96034dc1e740e385c8a3a6e2091e631a1b6f678b`. |
