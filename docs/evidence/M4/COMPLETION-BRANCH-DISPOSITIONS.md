# Completion branch dispositions

Turn numbers index player input in the [766-input route](full-completion-route.json).
The [native and Racket evidence](FULL-COMPLETION.md) includes exact game
text and checkpoints. The thief-specific backlog has dispositions and
checkpoint references in [gameplay-branches.json](gameplay-branches.json).

| Inventory item | Disposition and evidence |
|---|---|
| Thief combat, death and stolen treasures | Gated native-backed thief victory, bag release, chalice and painting recovery. The hero's ordinary retreat and healing are part of the route. The thief's independent retreat, chance appearance, disarm, gifts or throws, and same-room theft are optional combat branches. |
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
