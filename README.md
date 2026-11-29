# SUPER MARIO ENGINE

EL2003 Computer Organization and Assembly Language, Semester Project (Fall 2026).
A 16-bit platform game in x86 assembly (NASM), run as `MARIO.COM` in DOSBox.

## Team

| Name | Roll number | Modules |
|------|-------------|---------|
| Firzam Ahmed | 25F-0624 | 1, 2, 3, 5, 6 (suggested, change if needed) |
| Umm e Aiman | 25F-0608 | 7, 8, 9, 10, 11 (suggested, change if needed) |
| Maimoona Noreen | 25F-0812 | 4, 12, 13, 14, 15 (suggested, change if needed) |

The names on the title screen are the strings `s_team1`, `s_team2` and `s_team3` in `mario.asm`.

## Files

| File | Purpose |
|------|---------|
| `mario.asm` | Complete source code (one file) |
| `mario.com` | Assembled game |
| `run.bat` | Double click in Windows: opens DOSBox and starts the game |
| `dosbox.conf` | DOSBox settings used by `run.bat` (CPU cycles = max) |
| `build.bat` | Assembles `mario.asm` into `mario.com` |

## Build and run

Like the lab tasks, inside DOSBox:

```
mount c c:\path\to\this\folder
c:
nasm mario.asm -o mario.com
mario.com
```

Or double click `run.bat` (DOSBox 0.74-3 must be installed; if it is in another
folder, edit the `DOSBOX` line at the top of `run.bat`).

If you run the game in your own DOSBox window and it feels slow, press
Ctrl+F12 a few times (more CPU cycles) or set `cycles=max` in your DOSBox config.
The game speed itself does not change, only how smooth the picture is.

## Controls

| Key | Action |
|-----|--------|
| Left / Right arrow | Move |
| Left Shift (hold) | Run |
| Space | Jump (hold = higher) |
| Up / Down arrow | Move the menu highlight |
| Enter | Select, continue on end screens |
| P | Pause / resume |
| Esc | Back to title / exit from the title |

Debug keys (for the demo, only while playing):

| Key | Action |
|-----|--------|
| T | Clock = 5 seconds (test "time up") |
| C | Coins = 99 (next coin gives an extra life) |

## Memory choices

- `.COM` program: code, data and stack share one 64 KB segment, entry at `0100h`.
- Frame buffer: DOS gives a `.COM` program all free memory, so the 64 KB segment
  right after the program (`CS + 1000h`) is free. The 64,000-byte off-screen buffer
  lives there (`bufseg`). Every frame is drawn into it, then copied to video memory
  `A000h` with one `REP MOVSW`.
- Level map: `map_orig` (never changed) and `map` (working copy). `ResetLevel`
  copies the original into the working copy with one `REP MOVSB`.
- The BIOS 8x8 font is copied into our own table at start (INT 10h, AX = 1130h).

## Game states

The state variable `state` selects an update procedure and a draw procedure from
two jump tables (`updtab`, `drawtab`).

- TITLE: Up/Down move the highlight. Enter on START GAME starts a new game; Enter
  on EXIT or Esc leaves the program.
- PLAYING: the normal game. P pauses, Esc returns to the title. Death goes to
  DYING, touching the flag pole goes to WIN SEQUENCE.
- PAUSED: the picture stays, nothing moves, the clock stops. P resumes, Esc goes
  to the title.
- DYING: Mario hops up and falls off the screen (about 1.5 s). Then a life is
  taken: LIFE LOST if lives are left, otherwise GAME OVER.
- LIFE LOST: world name, Mario and lives left for 2 seconds, then the level is
  reset and PLAYING starts again.
- WIN SEQUENCE: Mario slides down the pole, then goes into the castle (he
  disappears) for 1 second. The time bonus is added.
- LEVEL COMPLETE: score, coins, time left and time bonus. Enter returns to the title.
- GAME OVER: final score. Enter returns to the title.
- EXIT: timer rate and interrupt vectors are restored, text mode, back to DOS.

## Where each module is in the code

| Module | Procedures / data |
|--------|-------------------|
| 1 Program skeleton | constants, `start`, `quit`, variables |
| 2 Video mode, colours | `SetPalette`, `paltab`, `PutPixel`, `FillRect`, `DrawBox` |
| 3 Level map, tiles | `map_orig`, `GetTile`, `SolidAt`, `DrawTile`, `DrawMap`, `ResetLevel` |
| 4 Sprites | sprite data (`spr_...`), `DrawSprite` (mirror, clipping, transparency) |
| 5 Frame buffer | `ClearBuffer` (REP STOSW), `CopyBuffer` (REP MOVSW) |
| 6 Camera | `UpdateCamera`, `DrawMap`, `DrawEntities` |
| 7 Keyboard | `KbdISR` (INT 9, port 60h, key table) |
| 8 Timer | `TimerISR` (INT 8, 30 Hz), `WaitTick`, `UpdateClock` |
| 9 Physics | `UpdateMario`, `MoveX`, `MoveY` (8.8 fixed point) |
| 10 Collision | `MoveX`, `MoveY`, `GetTile`, `SolidAt`, `Overlap`, `CheckPoint` |
| 11 Enemies | `UpdateEnemies`, `UpdateEnemy`, `EnemyContacts`, `HeroVsOne` |
| 12 Blocks, coins, mushroom | `HitBlock`, `CheckPoint`, `AddCoin` |
| 13 Score, HUD | `AddScore` (32-bit ADD/ADC), `DrawNumber` (division by 10), `DrawHUD`, `DrawList` |
| 14 States and screens | `mainloop`, `updtab`, `drawtab`, `TitleUpd`, `TitleDraw`, ... |
| 15 Win, lose, restart, exit | `StartDeath`, `DyingUpd`, `StartWin`, `WinUpd`, `ResetLevel`, `NewGame`, `quit` |

All procedures take their inputs on the stack (`[bp+4]`, `[bp+6]`, ...) and keep
every register they do not return (`pusha`/`popa` or `push`/`pop`).

## Deviations from the manual

- Positions use 8.8 fixed point with a 16-bit whole part (a fraction byte plus a
  word), because the level is 960 pixels wide and 8 bits cannot hold it. Speeds
  are 8.8 exactly as in Appendix A.5. The carry from the fraction is added with ADC.
- The timer runs at 30 ticks per second. The original BIOS timer handler is still
  called at its normal 18.2 Hz rate (a counter decides when), so the DOS clock
  stays correct. The normal rate is restored on exit.
- If drawing a frame takes longer than one tick (slow DOSBox settings), the game
  runs the missed updates before drawing, so the game speed stays the same.
- Tile codes are the letters of the level map (`. # B ? M E [ ] { } S o | ^`),
  turned into numbers 0 to 13 at start (REPNE SCASB on `tilechars`).
- After the flag, Mario disappears into the castle instead of walking to a door.

## Bonus features

- Walking animation for Mario and the Goombas.
- A coin pops out of a "?" block when it is hit.

## Known limitations

- One level, no sound.
- Holding P makes the keyboard repeat the key, so the pause can toggle again.
- Holding Space while landing does not jump again; Space must be released first
  (this is on purpose, to stop endless jumping).
