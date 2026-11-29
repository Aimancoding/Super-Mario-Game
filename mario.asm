; ================================================================
;  SUPER MARIO ENGINE
;  EL2003 Computer Organization and Assembly Language
;  Semester Project - Fall 2026
;
;  A 16-bit x86 real mode game (.COM file) for DOSBox.
;  Build:  nasm mario.asm -o mario.com
;  Run:    mario.com            (or double click run.bat)
; ================================================================
[org 0x0100]

jmp start

; ======================= constants ==============================
MAP_W     equ 60                ; level width in tiles
MAP_H     equ 12                ; level height in tiles (row 0 = HUD)
LEVEL_PX  equ MAP_W*16          ; level width in pixels (960)
CAM_MAX   equ LEVEL_PX-320      ; last camera position (640)

; colours: every colour index is a letter, set up in paltab
SKY       equ 'C'
BLACK     equ 'K'
WHITE     equ 'W'
YELLOW    equ 'Y'
RED       equ 'R'
GREY      equ 'D'

; tile codes (position of the map letter in tilechars)
T_SKY     equ 0
T_GROUND  equ 1
T_BRICK   equ 2
T_QCOIN   equ 3                 ; "?" block with a coin
T_QMUSH   equ 4                 ; "?" block with a mushroom
T_EMPTY   equ 5
T_COIN    equ 11
T_POLE    equ 12                ; 12 and 13 are both flag pole tiles

; entity record (16 bytes) used by Mario, enemies and mushrooms
E_TYPE    equ 0                 ; byte: 0 = empty, bit 7 = waiting
E_GND     equ 1                 ; byte: 1 = standing on solid ground
E_XF      equ 2                 ; byte: fraction of x
E_X       equ 3                 ; word: x in whole pixels (world)
E_YF      equ 5                 ; byte: fraction of y
E_Y       equ 6                 ; word: y of the top in whole pixels
E_VX      equ 8                 ; word: x speed, 8.8 fixed point
E_VY      equ 10                ; word: y speed, 8.8 fixed point
E_TIM     equ 12                ; word: timer
E_H       equ 14                ; word: height in pixels
ESIZE     equ 16
MAXEN     equ 8                 ; size of the enemy table

EN_GOOMBA equ 1
EN_KOOPA  equ 2
EN_SHELL  equ 3
EN_FLAT   equ 4                 ; stomped Goomba
EN_MUSH   equ 5

; physics, 8.8 fixed point, 30 frames per second (Appendix A.5)
ACCEL     equ 0x0020
FRICTION  equ 0x0010
MAXWALK   equ 0x0180
MAXRUN    equ 0x0280
GRAVITY   equ 0x0040
MAXFALL   equ 0x0400
JUMPV     equ -0x0580
JUMPCUT   equ -0x0200
BOUNCE    equ -0x0300
DIEV      equ -0x0500           ; death hop (about 48 pixels high)
GOOMBAV   equ -0x0080
KOOPAV    equ -0x00c0
SHELLV    equ 0x0300
MUSHV     equ 0x0100

TIMER_DIV equ 39773             ; 1193182 / 30 = 30 timer ticks per second
INV_TIME  equ 60                ; 2 seconds of blinking

; game states
ST_TITLE  equ 0
ST_PLAY   equ 1
ST_PAUSE  equ 2
ST_DYING  equ 3
ST_LOST   equ 4
ST_WIN    equ 5
ST_DONE   equ 6
ST_OVER   equ 7
ST_EXIT   equ 8

; scan codes
K_ESC     equ 0x01
K_ENTER   equ 0x1c
K_SPACE   equ 0x39
K_SHIFT   equ 0x2a
K_LEFT    equ 0x4b
K_RIGHT   equ 0x4d
K_UP      equ 0x48
K_DOWN    equ 0x50
K_P       equ 0x19
K_T       equ 0x14              ; debug: time = 5
K_C       equ 0x2e              ; debug: coins = 99

; ======================= start ==================================
start:
cld
mov ax, cs
add ax, 0x1000                  ; the 64 KB segment after our program is free
mov [bufseg], ax                ; it holds the off-screen frame buffer

; copy the BIOS 8x8 font into our font table
push ds
mov ax, 0x1130
mov bh, 3
int 0x10                        ; es:bp -> BIOS 8x8 font
mov si, bp
push es
pop ds                          ; ds:si = BIOS font
push cs
pop es                          ; es:di = our table
mov di, font
mov cx, 1024                    ; 128 characters x 8 bytes
rep movsb
pop ds

; sprite pixels '.' become colour 0 (transparent)
mov si, spr_start
mov cx, spr_end-spr_start
fix1:
cmp byte [si], '.'
jne fix2
mov byte [si], 0
fix2:
inc si
loop fix1

; map letters become tile codes (position of the letter in tilechars)
mov si, map_orig
mov cx, MAP_W*MAP_H
fix3:
push cx
mov al, [si]
mov di, tilechars
mov cx, 14
repne scasb                     ; search the letter in tilechars
sub di, tilechars+1             ; di = position of the letter
mov ax, di
mov [si], al
inc si
pop cx
loop fix3

mov ax, 0x0013
int 0x10                        ; VGA mode 13h: 320 x 200, 256 colours
call SetPalette

; save the old keyboard and timer handlers, then install ours
mov ax, 0x3509
int 0x21                        ; es:bx = old INT 9 handler
mov [oldkb], bx
mov [oldkb+2], es
mov ax, 0x3508
int 0x21                        ; es:bx = old INT 8 handler
mov [oldtimer], bx
mov [oldtimer+2], es
push cs
pop es
mov dx, KbdISR
mov ax, 0x2509
int 0x21                        ; ds:dx = new INT 9 handler
mov dx, TimerISR
mov ax, 0x2508
int 0x21
; timer channel 0 at 30 ticks per second
mov al, 0x36
out 0x43, al                    ; channel 0, low byte then high byte
mov ax, TIMER_DIV
out 0x40, al
mov al, ah
out 0x40, al

; ======================= main loop ==============================
; Every timer tick runs one update of the current state. If drawing
; was slow and ticks were missed, extra updates are run so the game
; speed stays the same on every PC. Then the frame is drawn once.
mainloop:
call WaitTick                   ; ax = ticks passed since last time
mov cx, ax
ml1:
inc word [frame]
mov bx, [state]
shl bx, 1                       ; word table
call [updtab+bx]                ; update procedure of this state
cmp word [state], ST_EXIT
je quit
loop ml1
mov bx, [state]
shl bx, 1
call [drawtab+bx]               ; draw procedure of this state
call CopyBuffer                 ; show the finished frame
jmp mainloop

quit:
mov al, 0x36
out 0x43, al
xor al, al
out 0x40, al                    ; divisor 0 = 65536: normal 18.2 Hz
out 0x40, al
push ds
lds dx, [oldtimer]              ; ds:dx = old timer handler
mov ax, 0x2508
int 0x21
pop ds
push ds
lds dx, [oldkb]
mov ax, 0x2509
int 0x21
pop ds
mov ax, 0x0003
int 0x10                        ; back to text mode
mov ax, 0x4c00
int 0x21

; ======================= interrupts =============================
; KbdISR - INT 9: reads a scan code and updates the key table
; in: port 0x60   out: keys, lastkey   changes: none
KbdISR:
push ax
push bx
in al, 0x60                     ; scan code from the keyboard
cmp al, 0xe0
je kb3                          ; arrow key prefix byte: ignore it
mov bl, al
and bx, 0x007f                  ; bx = key number (release bit removed)
test al, 0x80                   ; bit 7 set = key released
jnz kb2
mov byte [cs:keys+bx], 1
mov [cs:lastkey], al            ; last key pressed (used by menus)
jmp kb3
kb2:
mov byte [cs:keys+bx], 0
kb3:
mov al, 0x20
out 0x20, al                    ; end of interrupt
pop bx
pop ax
iret

; TimerISR - INT 8: counts game ticks (30 per second)
; The old BIOS handler is chained only every 65536 PIT counts, so the
; DOS clock still runs at its normal speed.   changes: none
TimerISR:
push ax
inc word [cs:ticks]
mov ax, TIMER_DIV
add [cs:tickacc], ax
jc ti1                          ; carry: a normal 18.2 Hz tick has passed
mov al, 0x20
out 0x20, al                    ; end of interrupt
pop ax
iret
ti1:
pop ax
jmp far [cs:oldtimer]           ; old handler sends EOI and does IRET

; WaitTick - waits for the next timer tick
; in: none   out: ax = ticks passed (1 to 4)   changes: ax
WaitTick:
hlt                             ; sleep until an interrupt arrives
mov ax, [ticks]
sub ax, [lasttick]
jz WaitTick                     ; no new tick yet
add [lasttick], ax
cmp ax, 4
jbe wt1
mov ax, 4                       ; never catch up more than 4 frames
wt1:
ret

; ======================= game states ============================
; TitleUpd - Up/Down move the highlight, Enter selects, Esc exits
; in: lastkey   out: state   changes: none
TitleUpd:
pusha
mov al, [lastkey]
mov byte [lastkey], 0
cmp al, K_UP
je tu1
cmp al, K_DOWN
jne tu2
tu1:
xor word [menusel], 1           ; toggle START GAME / EXIT
jmp tu4
tu2:
cmp al, K_ESC
je tu3
cmp al, K_ENTER
jne tu4
cmp word [menusel], 0
jne tu3
call NewGame
jmp tu4
tu3:
mov word [state], ST_EXIT
tu4:
popa
ret

; TitleDraw - title screen with the menu and team details
; in: menusel   out: frame buffer   changes: none
TitleDraw:
pusha
push SKY
call ClearBuffer
mov cx, 20                      ; two rows of ground tiles
xor ax, ax
td1:
push ax
push 10
push T_GROUND
call DrawTile
push ax
push 11
push T_GROUND
call DrawTile
add ax, 16
loop td1
push 40
push 14
push 240
push 52
call DrawBox
mov cx, 52                      ; dotted line between the title rows
mov ax, 58
td2:
push ax
push 40
push WHITE
call PutPixel
add ax, 4
loop td2
push title_list
call DrawList
mov ax, YELLOW                  ; selected item yellow, the other white
mov bx, WHITE
mov dx, 84                      ; y of the '>' arrow
cmp word [menusel], 0
je td3
xchg ax, bx
mov dx, 100
td3:
push 120
push 84
push ax
push s_start
call DrawString
push 144
push 100
push bx
push s_exit
call DrawString
push 104
push dx
push YELLOW
push '>'
call DrawChar
push 48                         ; Mario and a Goomba on the ground
push 144
push spr_mstand
push 0
call DrawSprite
push 256
push 144
push spr_goomba
push 0
call DrawSprite
popa
ret

; NewGame - score, coins and lives for a new game, then the level
; in: none   out: game variables   changes: none
NewGame:
mov word [scorelo], 0
mov word [scorehi], 0
mov word [coins], 0
mov word [lives], 3
call ResetLevel
mov word [state], ST_PLAY
ret

; ResetLevel - map, enemies, Mario, camera and clock for a new life
; in: none   out: level variables   changes: none
ResetLevel:
pusha
mov si, map_orig                ; working map = original map
mov di, map
mov cx, MAP_W*MAP_H
rep movsb                       ; one block move restores every block
mov di, enemies                 ; empty the enemy table
mov cx, MAXEN*ESIZE/2
xor ax, ax
rep stosw
mov di, hero                    ; empty Mario's record
mov cx, ESIZE/2
rep stosw
mov si, enstart                 ; place the enemies from the start table
mov di, enemies
rl1:
lodsw                           ; type (0 = end of the table)
or ax, ax
jz rl3
or al, 0x80                     ; waiting until the camera comes near
mov [di+E_TYPE], al
lodsw
mov [di+E_X], ax
mov word [di+E_Y], 144          ; standing on the ground (row 9)
mov word [di+E_H], 16
mov ax, GOOMBAV
cmp byte [di+E_TYPE], EN_KOOPA+0x80
jne rl2
mov ax, KOOPAV
rl2:
mov [di+E_VX], ax               ; enemies walk to the left
add di, ESIZE
jmp rl1
rl3:
mov word [hero+E_X], 32         ; Mario at the level start, Small
mov word [hero+E_Y], 144
mov word [hero+E_H], 16
mov word [hp], 1
mov word [camx], 0
mov word [gtime], 300
mov word [secticks], 0
mov word [invuln], 0
mov word [chain], 0
mov word [facing], 0
mov word [poptime], 0
mov word [hidehero], 0
mov byte [touchflag], 0
mov byte [jumplock], 1
mov byte [lastkey], 0
popa
ret

; PlayUpd - one frame of the game (order of Section 5.13)
; in: keys   out: game variables   changes: none
PlayUpd:
pusha
mov al, [lastkey]
cmp al, K_P
jne pu1
mov word [state], ST_PAUSE
jmp pu4
pu1:
cmp al, K_ESC
jne pu2
mov word [state], ST_TITLE
jmp pu4
pu2:
cmp al, K_T
jne pu3
mov word [gtime], 5             ; debug key T: 5 seconds left
jmp pu4
pu3:
cmp al, K_C
jne pu5
mov word [coins], 99            ; debug key C: 99 coins
pu4:
mov byte [lastkey], 0
cmp word [state], ST_PLAY
jne pu9
pu5:
call UpdateMario
call UpdateEnemies
call HeroVsEnemies
cmp word [state], ST_PLAY       ; Mario may have died
jne pu9
call UpdateClock
cmp word [state], ST_PLAY
jne pu9
cmp word [hero+E_Y], MAP_H*16   ; top of Mario below the map: pit
jl pu6
push 0
call StartDeath
jmp pu9
pu6:
cmp byte [touchflag], 0
je pu7
call StartWin
jmp pu9
pu7:
call UpdateCamera
pu9:
popa
ret

; PauseUpd - P resumes the game, Esc goes back to the title
; in: lastkey   out: state   changes: none
PauseUpd:
pusha
mov al, [lastkey]
mov byte [lastkey], 0
cmp al, K_P
jne pa1
mov word [state], ST_PLAY
pa1:
cmp al, K_ESC
jne pa2
mov word [state], ST_TITLE
pa2:
popa
ret

; PauseDraw - frozen game picture with a PAUSED box
; in: none   out: frame buffer   changes: none
PauseDraw:
call DrawGame
push 76
push 76
push 168
push 44
call DrawBox
push pause_list
call DrawList
ret

; DyingUpd - death animation: Mario falls with gravity, no collisions
; in: timer   out: state   changes: none
DyingUpd:
pusha
mov byte [lastkey], 0
mov ax, [hero+E_VY]
add ax, GRAVITY
mov [hero+E_VY], ax
cwd
add [hero+E_YF], ax             ; 8.8 speed added to the position
adc [hero+E_Y+1], dl
dec word [timer]
jnz dy1
dec word [lives]
mov word [state], ST_OVER
cmp word [lives], 0
je dy1
mov word [state], ST_LOST
mov word [timer], 60            ; life-lost screen for 2 seconds
dy1:
popa
ret

; LostUpd - after 2 seconds the level restarts
; in: timer   out: state   changes: none
LostUpd:
dec word [timer]
jnz lu1
call ResetLevel
mov word [state], ST_PLAY
lu1:
ret

; LostDraw - black screen with the world name and lives left
; in: lives   out: frame buffer   changes: none
LostDraw:
push BLACK
call ClearBuffer
push 100
push 56
push 120
push 68
call DrawBox
push 128
push 92
push spr_mstand
push 0
call DrawSprite
push lost_list
call DrawList
ret

; WinUpd - Mario slides down the pole, then enters the castle
; in: timer   out: state, score   changes: none
WinUpd:
pusha
mov byte [lastkey], 0
mov ax, [hero+E_Y]
add ax, [hero+E_H]              ; ax = feet
cmp ax, 144
jge wu1
add word [hero+E_Y], 3          ; slide down to the base block
jmp wu2
wu1:
mov word [hidehero], 1          ; Mario has gone into the castle
dec word [timer]
jnz wu2
mov ax, [gtime]
mov bx, 50
mul bx                          ; time bonus = seconds left x 50
mov [bonus], ax
push ax
call AddScore
mov word [state], ST_DONE
wu2:
popa
ret

; EnterUpd - Enter returns to the title (level complete, game over)
; in: lastkey   out: state   changes: none
EnterUpd:
cmp byte [lastkey], K_ENTER
jne eu1
mov word [state], ST_TITLE
eu1:
mov byte [lastkey], 0
ret

; DoneDraw - level complete screen with the time bonus
; in: none   out: frame buffer   changes: none
DoneDraw:
push BLACK
call ClearBuffer
push 40
push 30
push 240
push 140
call DrawBox
push done_list
call DrawList
ret

; OverDraw - game over screen with the final score
; in: none   out: frame buffer   changes: none
OverDraw:
push BLACK
call ClearBuffer
push 60
push 60
push 200
push 80
call DrawBox
push over_list
call DrawList
ret

; ======================= Mario ==================================
; UpdateMario - keys, speed, jump, movement with tile collision
; in: keys   out: hero record   changes: none
UpdateMario:
pusha
; ---- horizontal speed ----
mov bx, MAXWALK                 ; bx = speed limit
cmp byte [keys+K_SHIFT], 0
je um1
mov bx, MAXRUN                  ; Shift held: run
um1:
mov ax, [hero+E_VX]
cmp byte [keys+K_RIGHT], 0
je um2
mov word [facing], 0
add ax, ACCEL
cmp ax, 0
jge um6
add ax, ACCEL                   ; still moving left: brake faster
jmp um6
um2:
cmp byte [keys+K_LEFT], 0
je um3
mov word [facing], 1
sub ax, ACCEL
cmp ax, 0
jle um6
sub ax, ACCEL                   ; still moving right: brake faster
jmp um6
um3:
cmp ax, 0                       ; no direction key: friction
je um6
jl um4
sub ax, FRICTION
jge um6
xor ax, ax
jmp um6
um4:
add ax, FRICTION
jle um6
xor ax, ax
um6:
cmp ax, bx                      ; limit the speed to -bx .. +bx
jle um7
mov ax, bx
um7:
neg bx
cmp ax, bx
jge um8
mov ax, bx
um8:
mov [hero+E_VX], ax
; ---- jump: only from the ground, Space released between jumps ----
cmp byte [keys+K_SPACE], 0
jne um9
mov byte [jumplock], 0
cmp word [hero+E_VY], JUMPCUT   ; Space released while rising fast:
jge um10
mov word [hero+E_VY], JUMPCUT   ; cut the jump (variable height)
jmp um10
um9:
cmp byte [jumplock], 0
jne um10
cmp byte [hero+E_GND], 0
je um10                         ; no double jump
mov word [hero+E_VY], JUMPV
mov byte [jumplock], 1
um10:
; ---- move one axis at a time ----
mov ax, [hero+E_Y]
mov [oldy], ax                  ; kept for the stomp test
push hero
call MoveX
jnc um11
mov word [hero+E_VX], 0         ; wall in front
um11:
push hero
call MoveY
jnc um12
mov ax, [hero+E_X]              ; head hit a tile: trigger the block
add ax, 8                       ; above the centre of the head
push ax
mov ax, [hero+E_Y]
dec ax
push ax
call HitBlock
um12:
cmp byte [hero+E_GND], 0
je um13
mov word [chain], 0             ; landing resets the stomp chain
um13:
cmp word [hero+E_X], LEVEL_PX-16
jle um14
mov word [hero+E_X], LEVEL_PX-16  ; right end of the level
mov word [hero+E_VX], 0
um14:
; ---- coins and flag pole at the four corners of the hitbox ----
mov ax, [hero+E_X]
add ax, 2
mov bx, [hero+E_Y]
push ax
push bx
call CheckPoint
add ax, 11
push ax
push bx
call CheckPoint
add bx, [hero+E_H]
dec bx
push ax
push bx
call CheckPoint
sub ax, 11
push ax
push bx
call CheckPoint
popa
ret

; CheckPoint - collects a coin or touches the pole at one point
; in: px, py (stack)   out: map, touchflag, flagx   changes: none
CheckPoint:
push bp
mov bp, sp
pusha
push word [bp+6]
push word [bp+4]
call GetTile                    ; ax = tile, bx = map index
cmp al, T_COIN
jne cp1
mov byte [map+bx], T_SKY        ; the coin disappears from the map
call AddCoin
jmp cp2
cp1:
cmp al, T_POLE
jb cp2
mov byte [touchflag], 1         ; flag pole (tile 12 or 13)
mov ax, [bp+6]
and ax, 0xfff0
mov [flagx], ax                 ; x of the pole tile
cp2:
popa
pop bp
ret 4

; HitBlock - a block is hit from below by Mario's head
; in: px, py (stack)   out: map, score   changes: none
HitBlock:
push bp
mov bp, sp
pusha
push word [bp+6]
push word [bp+4]
call GetTile                    ; ax = tile, bx = map index
cmp al, T_QMUSH
je hb3                          ; mushroom block: code after the exit
cmp al, T_BRICK
jne hb1
cmp word [hp], 2
jne hb9                         ; Small Mario only bumps the brick
mov byte [map+bx], T_SKY        ; Super Mario breaks it
push 50
call AddScore
jmp hb9
hb1:
cmp al, T_QCOIN
jne hb9
mov byte [map+bx], T_EMPTY
call AddCoin
mov ax, [bp+6]                  ; coin pops out above the block
and ax, 0xfff0
mov [popx], ax
mov ax, [bp+4]
and ax, 0xfff0
sub ax, 16
mov [popy], ax
mov word [poptime], 10
hb9:
popa
pop bp
ret 4
hb3:
mov byte [map+bx], T_EMPTY
mov si, enemies                 ; find a free slot for the mushroom
mov cx, MAXEN
hb4:
cmp byte [si+E_TYPE], 0
je hb5
add si, ESIZE
loop hb4
jmp hb9                         ; table full: no mushroom
hb5:
mov di, si                      ; clear the record
mov cx, ESIZE/2
xor ax, ax
rep stosw
mov byte [si+E_TYPE], EN_MUSH
mov ax, [bp+6]
and ax, 0xfff0
mov [si+E_X], ax
mov ax, [bp+4]
and ax, 0xfff0
sub ax, 16                      ; on top of the block
mov [si+E_Y], ax
mov word [si+E_VX], MUSHV
mov word [si+E_H], 16
jmp hb9

; HeroVsEnemies - tests Mario against every record of the table
; in: hero, enemies   out: game variables   changes: none
HeroVsEnemies:
pusha
mov ax, [hero+E_VY]             ; speed before any bounce of this frame
mov si, enemies
mov cx, MAXEN
hv1:
push si
push ax
call HeroVsOne
add si, ESIZE
loop hv1
popa
ret

; HeroVsOne - stomp, kick, damage or mushroom for one record
; in: record, Mario's y speed (stack)   out: game variables
HeroVsOne:
push bp
mov bp, sp
pusha
mov si, [bp+6]                  ; the record
mov al, [si+E_TYPE]
cmp al, EN_FLAT
je ho_end                       ; flat Goomba cannot be touched
or al, al
jz ho_end                       ; empty slot
test al, 0x80
jnz ho_end                      ; still waiting
push hero
push si
call Overlap
jc ho1
ho_end:
popa
pop bp
ret 4
ho1:
cmp al, EN_MUSH
jne ho2
mov byte [si+E_TYPE], 0         ; mushroom: +1000, Small becomes Super
push 1000
call AddScore
cmp word [hp], 2
je ho_end
mov word [hp], 2
mov word [hero+E_H], 32
sub word [hero+E_Y], 16         ; feet stay at the same place
jmp ho_end
ho2:
cmp word [bp+4], 0              ; stomp test: Mario falling, and his
jle ho_side                     ; feet were above the upper half of the
mov ax, [oldy]                  ; enemy in the previous frame
add ax, [hero+E_H]
mov dx, [si+E_Y]
add dx, 8
cmp ax, dx
jg ho_side
cmp byte [si+E_TYPE], EN_SHELL
jne ho3
cmp word [si+E_VX], 0
je ho_kick                      ; stomping a still shell kicks it
mov word [si+E_VX], 0           ; stomping a sliding shell stops it
jmp ho5
ho3:
cmp byte [si+E_TYPE], EN_GOOMBA
jne ho4
mov byte [si+E_TYPE], EN_FLAT
mov word [si+E_TIM], 30         ; flat for 1 second
jmp ho5
ho4:
mov byte [si+E_TYPE], EN_SHELL  ; Koopa goes into its shell
mov word [si+E_VX], 0
ho5:
call StompPoints
mov ax, BOUNCE
cmp byte [keys+K_SPACE], 0
je ho6
mov ax, JUMPV                   ; jump key held: higher bounce
ho6:
mov [hero+E_VY], ax
jmp ho_end
ho_kick:
push 400
call AddScore
mov word [si+E_TIM], 8          ; shell ignores Mario for 8 frames
mov ax, SHELLV
mov bx, [hero+E_X]
cmp bx, [si+E_X]
jle ho7                         ; Mario on the left: slide right
neg ax
ho7:
mov [si+E_VX], ax
jmp ho_end
ho_side:
cmp byte [si+E_TYPE], EN_SHELL
jne ho8
cmp word [si+E_TIM], 0
jne ho9                         ; just kicked: no damage
cmp word [si+E_VX], 0
je ho_kick                      ; touching a still shell kicks it
ho8:
cmp word [invuln], 0
jne ho9                         ; blinking: no damage
call HurtMario
ho9:
jmp ho_end

; HurtMario - Super becomes Small and blinks, Small Mario dies
; in: hp   out: hp, state   changes: none
HurtMario:
pusha
cmp word [state], ST_PLAY
jne hm2                         ; already dying
cmp word [hp], 2
jne hm1
mov word [hp], 1
mov word [hero+E_H], 16
add word [hero+E_Y], 16         ; feet stay at the same place
mov word [invuln], INV_TIME
jmp hm2
hm1:
push DIEV
call StartDeath
hm2:
popa
ret

; StartDeath - freezes the game and starts the death animation
; in: y speed of the hop (stack)   out: state   changes: none
StartDeath:
push bp
mov bp, sp
push ax
mov ax, [bp+4]
mov [hero+E_VY], ax
mov word [hero+E_VX], 0
mov byte [hero+E_GND], 0        ; jumping pose
mov word [invuln], 0
mov word [timer], 50            ; about 1.5 seconds
mov word [state], ST_DYING
pop ax
pop bp
ret 2

; StartWin - flag points by the height of Mario's feet
; in: hero, flagx   out: score, state   changes: none
StartWin:
pusha
mov bx, [hero+E_Y]
add bx, [hero+E_H]
dec bx                          ; bottom edge of Mario
sar bx, 4                       ; map row of the feet
cmp bx, 9
jle sw1
mov bx, 9
sw1:
shl bx, 1
push word [flagpts+bx]
call AddScore
mov ax, [flagx]
sub ax, 6                       ; Mario holds the pole
mov [hero+E_X], ax
mov word [hero+E_VX], 0
mov word [timer], 30            ; 1 second walking into the castle
mov word [state], ST_WIN
popa
ret

; UpdateClock - level clock, blink timer and the popping coin
; in: none   out: gtime, invuln   changes: none
UpdateClock:
cmp word [invuln], 0
je uk1
dec word [invuln]
uk1:
cmp word [poptime], 0
je uk2
dec word [poptime]
sub word [popy], 2              ; popping coin moves up
uk2:
inc word [secticks]
cmp word [secticks], 30         ; 30 ticks = 1 second
jb uk3
mov word [secticks], 0
dec word [gtime]
jnz uk3
push DIEV                       ; time is up: Mario dies
call StartDeath
uk3:
ret

; UpdateCamera - follows Mario after the middle, never moves back
; in: hero   out: camx   changes: none
UpdateCamera:
push ax
mov ax, [hero+E_X]
sub ax, 160                     ; camera that keeps Mario at x 160
cmp ax, CAM_MAX
jle uc1
mov ax, CAM_MAX                 ; end of the level
uc1:
cmp ax, [camx]
jle uc2                         ; never move the camera to the left
mov [camx], ax
uc2:
mov ax, [camx]
cmp [hero+E_X], ax
jge uc3
mov [hero+E_X], ax              ; invisible wall at the left edge
mov word [hero+E_VX], 0
uc3:
pop ax
ret

; ======================= enemies ================================
; UpdateEnemies - updates every record of the enemy table
; in: enemies   out: enemies   changes: none
UpdateEnemies:
pusha
mov si, enemies
mov cx, MAXEN
ue0:
push si
call UpdateEnemy
add si, ESIZE                   ; next record
loop ue0
popa
ret

; UpdateEnemy - moves one Goomba, Koopa, shell or mushroom
; in: record (stack)   out: record   changes: none
UpdateEnemy:
push bp
mov bp, sp
pusha
mov si, [bp+4]
mov al, [si+E_TYPE]
or al, al
jz ue9                          ; empty slot
test al, 0x80
jz ue2
mov ax, [camx]                  ; waiting: start walking when within
add ax, 320+16                  ; one tile of the screen
cmp [si+E_X], ax
jg ue9
and byte [si+E_TYPE], 0x7f      ; clear the waiting bit
ue2:
mov al, [si+E_TYPE]
cmp al, EN_FLAT
jne ue3
dec word [si+E_TIM]             ; flat Goomba disappears after 1 s
jnz ue9
mov byte [si+E_TYPE], 0
jmp ue9
ue3:
cmp word [si+E_TIM], 0          ; shell kick grace frames
je ue4
dec word [si+E_TIM]
ue4:
cmp al, EN_KOOPA                ; Koopa turns around at platform edges
jne ue6
cmp byte [si+E_GND], 0
je ue6
mov ax, [si+E_X]
add ax, 15                      ; ground just ahead of the front foot
cmp word [si+E_VX], 0
jg ue5
sub ax, 15
ue5:
mov bx, [si+E_Y]
add bx, 16
push ax
push bx
call SolidAt
jc ue6
neg word [si+E_VX]              ; no ground ahead: turn around
ue6:
push si
call MoveX
jnc ue7
neg word [si+E_VX]              ; wall: turn around
ue7:
push si
call MoveY
push si
call EnemyContacts
cmp word [si+E_Y], 200          ; fell below the map: remove
jge ue8
mov ax, [camx]
sub ax, 48
cmp [si+E_X], ax                ; far left of the screen: remove
jg ue9
ue8:
mov byte [si+E_TYPE], 0
ue9:
popa
pop bp
ret 2

; EnemyContacts - walkers turn at each other, a sliding shell kills
; in: entity record (stack)   out: enemies, score   changes: none
EnemyContacts:
push bp
mov bp, sp
pusha
mov si, [bp+4]
mov al, [si+E_TYPE]
cmp al, EN_SHELL
jne ec1
cmp word [si+E_VX], 0
je ec9                          ; a still shell does nothing
jmp ec2
ec1:
cmp al, EN_KOOPA
ja ec9                          ; only Goomba (1) and Koopa (2) walk
ec2:
mov di, enemies
mov cx, MAXEN
ec3:
cmp di, si
je ec8                          ; do not test against itself
mov al, [di+E_TYPE]
cmp al, EN_GOOMBA
je ec4
cmp al, EN_KOOPA
jne ec8
ec4:
push si
push di
call Overlap
jnc ec8
cmp byte [si+E_TYPE], EN_SHELL
jne ec5
mov byte [di+E_TYPE], 0         ; the shell knocks the enemy out
push 500
call AddScore
jmp ec8
ec5:
mov ax, [si+E_VX]               ; walk away from the other enemy
or ax, ax
jns ec6
neg ax                          ; ax = speed without sign
ec6:
mov bx, [si+E_X]
cmp bx, [di+E_X]
jge ec7                         ; we are on the right: go right
neg ax
ec7:
mov [si+E_VX], ax
ec8:
add di, ESIZE
loop ec3
ec9:
popa
pop bp
ret 2

; Overlap - rectangle test between two entity hitboxes (12 wide)
; in: record A, record B (stack)   out: CF = 1 if they overlap
Overlap:
push bp
mov bp, sp
pusha
mov si, [bp+6]                  ; record A
mov di, [bp+4]                  ; record B
mov ax, [si+E_X]
sub ax, [di+E_X]
jns ov1
neg ax                          ; ax = distance between the x values
ov1:
cmp ax, 12
jge ov2                         ; too far apart left/right
mov ax, [si+E_Y]
mov bx, [di+E_Y]
mov dx, bx
add dx, [di+E_H]
cmp ax, dx
jge ov2                         ; A is below B
add ax, [si+E_H]
cmp bx, ax
jge ov2                         ; B is below A
popa
pop bp
stc
ret 4
ov2:
popa
pop bp
clc
ret 4

; ======================= collision ==============================
; GetTile - tile code at a pixel of the level
; in: px, py (stack)   out: ax = tile code, bx = map index
GetTile:
push bp
mov bp, sp
push dx
mov ax, [bp+4]                  ; py
cmp ax, MAP_H*16
jae gt1                         ; above (negative) or below the map: sky
mov bx, [bp+6]                  ; px
cmp bx, LEVEL_PX
jae gt2                         ; outside the level: solid wall
shr ax, 4                       ; row = py / 16
shr bx, 4                       ; column = px / 16
mov dx, ax
shl ax, 6                       ; row * 64
shl dx, 2                       ; row * 4
sub ax, dx                      ; row * 60
add bx, ax                      ; bx = row * 60 + column
mov al, [map+bx]
xor ah, ah
jmp gt3
gt1:
mov ax, T_SKY
jmp gt3
gt2:
mov ax, T_GROUND
gt3:
pop dx
pop bp
ret 4

; SolidAt - is the tile at a pixel solid (codes 1 to 10)?
; in: px, py (stack)   out: CF = 1 if solid   changes: none
SolidAt:
push bp
mov bp, sp
push ax
push bx
push word [bp+6]
push word [bp+4]
call GetTile
dec al                          ; solid codes 1..10 become 0..9
cmp al, 10                      ; CF = 1 when al < 10 (unsigned)
pop bx
pop ax
pop bp
ret 4

; MoveX - adds the x speed and stops the entity at walls
; in: entity record (stack)   out: CF = 1 if it hit a wall
MoveX:
push bp
mov bp, sp
pusha
mov si, [bp+4]
mov ax, [si+E_VX]
or ax, ax
jz mx1                          ; not moving
cwd                             ; dx = 0 or -1 (sign of the speed)
add [si+E_XF], ax               ; speed added to fraction + low byte of x
adc [si+E_X+1], dl              ; carry and sign go into the high byte
mov ax, [si+E_X]
add ax, 13                      ; right side of the hitbox
cmp word [si+E_VX], 0
jg mx0
sub ax, 11                      ; moving left: left side of the hitbox
mx0:
mov bx, [si+E_Y]                ; test the top of that side
push ax
push bx
call SolidAt
jc mx2
mov cx, [si+E_H]
add bx, cx
dec bx                          ; bottom of that side
push ax
push bx
call SolidAt
jc mx2
shr cx, 1
sub bx, cx                      ; middle of that side
push ax
push bx
call SolidAt
jc mx2
mx1:
popa
pop bp
clc
ret 2
mx2:
and ax, 0xfff0                  ; left edge of the wall tile
sub ax, 14                      ; moving right: stop left of the wall
cmp word [si+E_VX], 0
jg mx3
add ax, 28                      ; moving left: stop right of the wall
mx3:
mov [si+E_X], ax
mov byte [si+E_XF], 0
popa
pop bp
stc
ret 2

; MoveY - gravity, y speed, landing on tiles and head hits
; in: entity record (stack)   out: CF = 1 if the head hit a tile
MoveY:
push bp
mov bp, sp
pusha
mov si, [bp+4]
mov ax, [si+E_VY]
add ax, GRAVITY                 ; gravity every frame
cmp ax, MAXFALL
jle my1
mov ax, MAXFALL                 ; limit of the fall speed
my1:
mov [si+E_VY], ax
cwd
add [si+E_YF], ax
adc [si+E_Y+1], dl
mov byte [si+E_GND], 0
mov bx, [si+E_Y]
mov cx, [si+E_X]
add cx, 2                       ; left side of the hitbox
cmp word [si+E_VY], 0
jl my3
add bx, [si+E_H]                ; falling: row just under the feet
push cx
push bx
call SolidAt
jc my2
add cx, 11                      ; right side of the hitbox
push cx
push bx
call SolidAt
jnc my5
my2:
and bx, 0xfff0
sub bx, [si+E_H]                ; stand on top of the tile
mov [si+E_Y], bx
mov byte [si+E_YF], 0
mov word [si+E_VY], 0
mov byte [si+E_GND], 1
jmp my5
my3:
push cx                         ; rising: row at the head
push bx
call SolidAt
jc my4
add cx, 11
push cx
push bx
call SolidAt
jnc my5
my4:
and bx, 0xfff0
add bx, 16                      ; just under the tile
mov [si+E_Y], bx
mov byte [si+E_YF], 0
mov word [si+E_VY], 0
popa
pop bp
stc
ret 2
my5:
popa
pop bp
clc
ret 2

; ======================= score ==================================
; AddScore - adds points to the 32-bit score, limit 999999
; in: points (stack)   out: scorelo, scorehi   changes: none
AddScore:
push bp
mov bp, sp
push ax
mov ax, [bp+4]
add [scorelo], ax
adc word [scorehi], 0           ; carry goes into the high word
cmp word [scorehi], 0x000f      ; 999999 = 0x000F423F
jb as2
ja as1
cmp word [scorelo], 0x423f
jbe as2
as1:
mov word [scorehi], 0x000f
mov word [scorelo], 0x423f
as2:
pop ax
pop bp
ret 2

; AddCoin - coin: +200 points, 100 coins give an extra life
; in: none   out: score, coins, lives   changes: none
AddCoin:
push 200
call AddScore
inc word [coins]
cmp word [coins], 100
jb ac1
mov word [coins], 0
call AddLife
ac1:
ret

; AddLife - one extra life, never more than 99
; in: none   out: lives   changes: none
AddLife:
cmp word [lives], 99
jae al1
inc word [lives]
al1:
ret

; StompPoints - points of the stomp chain (11th stomp = 1-UP)
; in: chain   out: score, chain   changes: none
StompPoints:
push bx
mov bx, [chain]
cmp bx, 10
jb sp1
call AddLife
jmp sp2
sp1:
shl bx, 1                       ; word table
push word [chainpts+bx]
call AddScore
sp2:
inc word [chain]
pop bx
ret

; ======================= drawing ================================
; DrawGame - draws the level, enemies, Mario and the HUD
; in: none   out: frame buffer   changes: none
DrawGame:
push SKY
call ClearBuffer
call DrawMap
call DrawEntities
call DrawHero
call DrawHUD
push 0
push 192
push 320
push 8
push BLACK
call FillRect                   ; bottom 8 rows stay black
ret

; DrawMap - draws the 20 (+1) visible tile columns
; in: camx   out: frame buffer   changes: none
DrawMap:
pusha
mov ax, [camx]
mov si, ax
shr si, 4                       ; first column = camx / 16
add si, map+MAP_W               ; address of that column in row 1
and ax, 15
neg ax
mov dx, ax                      ; its screen x = -(camx mod 16)
mov cx, 21
dm1:
mov di, si
mov bx, 1                       ; rows 1 to 11 (row 0 is the HUD)
dm2:
mov al, [di]
xor ah, ah
push dx
push bx
push ax
call DrawTile
add di, MAP_W                   ; same column, next row
inc bx
cmp bx, MAP_H
jb dm2
add dx, 16
inc si
loop dm1
popa
ret

; DrawTile - draws one map tile
; in: screen x, row, tile code (stack)   out: frame buffer
DrawTile:
push bp
mov bp, sp
pusha
mov bx, [bp+4]                  ; tile code
or bx, bx
jz dt3                          ; sky: nothing to draw
mov di, [bp+6]
shl di, 4                       ; y = row * 16
mov dx, [bp+8]                  ; screen x
cmp bx, T_COIN
jae dt2                         ; coin and pole have transparent pixels
cmp byte [tilemir+bx], 0
jne dt2                         ; mirrored tile
cmp dx, 320-16
ja dt2                          ; not fully on the screen
push es                         ; fast way: copy rows with block moves
mov es, [bufseg]
mov ax, di
shl di, 8
shl ax, 6
add di, ax
add di, dx                      ; di = y * 320 + x
shl bx, 1
mov si, [tilespr+bx]
mov dx, 16
dt1:
mov cx, 8
rep movsw                       ; one row = 16 pixels = 8 words
add di, 320-16                  ; start of the next row
dec dx
jnz dt1
pop es
jmp dt3
dt2:
push dx                         ; slow way: DrawSprite with clipping
push di
mov al, [tilemir+bx]
xor ah, ah
shl bx, 1
push word [tilespr+bx]
push ax
call DrawSprite
dt3:
popa
pop bp
ret 6

; DrawEntities - enemies, shells, mushrooms and the popping coin
; in: enemies, camx   out: frame buffer   changes: none
DrawEntities:
pusha
mov si, enemies
mov cx, MAXEN
de1:
mov bl, [si+E_TYPE]
or bl, bl
jz de4
test bl, 0x80
jnz de4                         ; waiting enemies are off the screen
mov ax, [si+E_X]
sub ax, [camx]                  ; screen x = world x - camera x
cmp ax, -16
jle de4
cmp ax, 320
jge de4
mov dx, 0                       ; sprites look left; mirror if moving right
cmp word [si+E_VX], 0
jle de2
mov dx, 1
de2:
cmp bl, EN_GOOMBA
jne de3
mov dx, [frame]                 ; Goomba walks: mirror every 8 frames
shr dx, 3
and dx, 1
de3:
xor bh, bh
shl bx, 1
push ax
push word [si+E_Y]
push word [enspr+bx]
push dx
call DrawSprite
de4:
add si, ESIZE
loop de1
cmp word [poptime], 0
je de5
mov ax, [popx]
sub ax, [camx]
push ax
push word [popy]
push spr_coin
push 0
call DrawSprite
de5:
popa
ret

; DrawHero - Mario with the pose for his movement (blinks if hurt)
; in: hero, hp, facing   out: frame buffer   changes: none
DrawHero:
pusha
cmp word [hidehero], 0
jne dh9
cmp word [invuln], 0
je dh1
test word [frame], 2
jnz dh9                         ; blinking: skip some frames
dh1:
mov si, 0                       ; pose: 0 stand, 1 run, 2 jump
cmp byte [hero+E_GND], 0
jne dh2
mov si, 2
jmp dh3
dh2:
cmp word [hero+E_VX], 0
je dh3
test word [frame], 4
jz dh3                          ; running: change the frame every 4
mov si, 1
dh3:
shl si, 1
mov ax, [facing]                ; bit 0: mirror when facing left
cmp word [hp], 2
jne dh4
or ax, 2                        ; bit 1: Super Mario is 16 x 32
add si, 6
dh4:
mov bx, [hero+E_X]
sub bx, [camx]
push bx
push word [hero+E_Y]
push word [herospr+si]
push ax
call DrawSprite
dh9:
popa
ret

; DrawHUD - score, coins, world, time, lives and health hearts
; in: none   out: frame buffer   changes: none
DrawHUD:
push ax
push 0
push 0
push 320
push 16
push BLACK
call FillRect
push hud_list
call DrawList
push 280                        ; heart 1 (character 3 of the font)
push 8
push RED
push 3
call DrawChar
mov ax, GREY                    ; heart 2 is filled for Super Mario
cmp word [hp], 2
jne hu1
mov ax, RED
hu1:
push 288
push 8
push ax
push 3
call DrawChar
pop ax
ret

; ======================= graphics routines ======================
; ClearBuffer - fills the whole frame buffer with one colour
; in: colour (stack)   out: frame buffer   changes: none
ClearBuffer:
push bp
mov bp, sp
pusha
push es
mov es, [bufseg]
xor di, di
mov al, [bp+4]
mov ah, al                      ; two pixels in one word
mov cx, 32000
rep stosw                       ; 64000 bytes in one block fill
pop es
popa
pop bp
ret 2

; CopyBuffer - copies the frame buffer to video memory (0xA000)
; in: none   out: screen   changes: none
CopyBuffer:
pusha
push ds
push es
mov ax, 0xa000
mov es, ax
mov ds, [bufseg]                ; ds:si = buffer, es:di = screen
xor si, si
xor di, di
mov cx, 32000
rep movsw                       ; one block move of 64000 bytes
pop es
pop ds
popa
ret

; PutPixel - one pixel into the frame buffer (offset = y*320 + x)
; in: x, y, colour (stack)   out: frame buffer   changes: none
PutPixel:
push bp
mov bp, sp
pusha
push es
mov es, [bufseg]
mov di, [bp+6]                  ; y
mov ax, di
shl di, 8                       ; y * 256
shl ax, 6                       ; y * 64
add di, ax                      ; y * 320
add di, [bp+8]                  ; + x
mov al, [bp+4]
mov [es:di], al
pop es
popa
pop bp
ret 6

; FillRect - filled rectangle, one block fill per row
; in: x, y, w, h, colour (stack)   out: frame buffer   changes: none
FillRect:
push bp
mov bp, sp
pusha
push es
mov es, [bufseg]
mov di, [bp+10]                 ; y
mov ax, di
shl di, 8
shl ax, 6
add di, ax
add di, [bp+12]                 ; di = y * 320 + x
mov al, [bp+4]                  ; colour
mov dx, [bp+6]                  ; rows
fr1:
push di
mov cx, [bp+8]                  ; width
rep stosb
pop di
add di, 320
dec dx
jnz fr1
pop es
popa
pop bp
ret 10

; DrawBox - black box with a yellow border
; in: x, y, w, h (stack)   out: frame buffer   changes: none
DrawBox:
push bp
mov bp, sp
push ax
push word [bp+10]
push word [bp+8]
push word [bp+6]
push word [bp+4]
push YELLOW
call FillRect                   ; outer rectangle = border
mov ax, [bp+10]
add ax, 3
push ax
mov ax, [bp+8]
add ax, 3
push ax
mov ax, [bp+6]
sub ax, 6
push ax
mov ax, [bp+4]
sub ax, 6
push ax
push BLACK
call FillRect                   ; inner rectangle
pop ax
pop bp
ret 8

; DrawSprite - 16 pixel wide sprite: transparency, mirroring, clipping
; in: x, y, address, flags (stack)  flags: bit 0 = mirror,
;     bit 1 = tall sprite (16 x 32)   changes: none
DrawSprite:
push bp
mov bp, sp
pusha
push es
mov es, [bufseg]
mov si, [bp+6]                  ; sprite pixels
mov bx, 1                       ; bx = +1: draw left to right
test byte [bp+4], 1
jz ds1
mov bx, -1                      ; mirrored: right to left
ds1:
mov cx, 16
test byte [bp+4], 2
jz ds2
mov cx, 32                      ; tall sprite: 32 rows
ds2:
push cx
mov di, [bp+8]                  ; y of this row
cmp di, 200
jae ds6                         ; above or below the screen: skip row
mov ax, di
shl di, 8
shl ax, 6
add di, ax                      ; di = y * 320
mov dx, [bp+10]                 ; dx = x of the pixel
cmp bx, 1
je ds3
add dx, 15                      ; mirrored: start at the right side
ds3:
add di, dx                      ; di = address of the pixel
mov cx, 16
ds4:
lodsb                           ; colour of the next pixel
or al, al
jz ds5                          ; colour 0 is transparent
cmp dx, 320
jae ds5                         ; off the left/right edge
mov [es:di], al                 ; (a negative x is a big unsigned number)
ds5:
add dx, bx
add di, bx
loop ds4
jmp ds7
ds6:
add si, 16                      ; skip the pixels of this row
ds7:
pop cx
inc word [bp+8]                 ; next screen row
loop ds2
pop es
popa
pop bp
ret 8

; DrawChar - one 8 x 8 character from the font, bit by bit
; in: x, y, colour, character (stack)   out: frame buffer
DrawChar:
push bp
mov bp, sp
pusha
push es
mov es, [bufseg]
mov si, [bp+4]                  ; character code
shl si, 3                       ; 8 bytes per character
add si, font
mov di, [bp+8]                  ; y
mov ax, di
shl di, 8
shl ax, 6
add di, ax
add di, [bp+10]                 ; di = y * 320 + x
mov al, [bp+6]                  ; colour
mov dx, 8
dc1:
mov ah, [si]                    ; 8 pixels of this row as bits
inc si
mov cx, 8
dc2:
shl ah, 1                       ; next bit goes into the carry flag
jnc dc3
mov [es:di], al
dc3:
inc di
loop dc2
add di, 320-8
dec dx
jnz dc1
pop es
popa
pop bp
ret 8

; DrawString - text that ends with 0
; in: x, y, colour, string address (stack)   out: frame buffer
DrawString:
push bp
mov bp, sp
pusha
mov si, [bp+4]
mov bx, [bp+10]                 ; x of the next character
dst1:
lodsb
or al, al
jz dst2
xor ah, ah
push bx
push word [bp+8]
push word [bp+6]
push ax
call DrawChar
add bx, 8
jmp dst1
dst2:
popa
pop bp
ret 8

; DrawNumber - 32-bit number as decimal digits with leading zeros
; in: x, y, colour, high word, low word, digits (stack)
DrawNumber:
push bp
mov bp, sp
pusha
mov si, [bp+8]                  ; high word
mov di, [bp+6]                  ; low word
mov cx, [bp+4]                  ; number of digits
mov bx, 10
dn1:
mov ax, si
xor dx, dx
div bx                          ; divide the high word by 10
mov si, ax
mov ax, di
div bx                          ; then the low word (with the remainder)
mov di, ax
push dx                         ; remainder = next digit from the right
loop dn1
mov cx, [bp+4]
mov bx, [bp+14]                 ; x
dn2:
pop ax                          ; digits come back left to right
add ax, '0'
push bx
push word [bp+12]
push word [bp+10]
push ax
call DrawChar
add bx, 8
loop dn2
popa
pop bp
ret 12

; DrawList - draws a table of texts and numbers
; in: list address (stack). Item: x, y, colour, address, digits.
;     digits 0 = string, 6 = 32-bit score, else a 16-bit variable.
DrawList:
push bp
mov bp, sp
pusha
mov si, [bp+4]
dl1:
mov ax, [si]
cmp ax, -1
je dl4                          ; end of the list
push ax
push word [si+2]
push word [si+4]
mov bx, [si+6]
mov cx, [si+8]
or cx, cx
jnz dl2
push bx
call DrawString
jmp dl3
dl2:
xor dx, dx                      ; high word = 0 for 16-bit numbers
cmp cx, 6
jne dl5
mov dx, [bx+2]                  ; the score: high word follows
dl5:
push dx
push word [bx]
push cx
call DrawNumber
dl3:
add si, 10
jmp dl1
dl4:
popa
pop bp
ret 2

; SetPalette - writes our colours into the VGA colour registers
; in: paltab   out: VGA palette   changes: none
SetPalette:
pusha
mov si, paltab
pal1:
lodsb                           ; colour index (0 = end of table)
or al, al
jz pal2
mov dx, 0x3c8
out dx, al                      ; select the colour register
inc dx                          ; 0x3c9 = colour data port
lodsb
out dx, al                      ; red   (0 to 63)
lodsb
out dx, al                      ; green
lodsb
out dx, al                      ; blue
jmp pal1
pal2:
popa
ret

; ======================= variables ==============================
bufseg    dw 0                  ; segment of the frame buffer
oldkb     dd 0                  ; old INT 9 handler (offset, segment)
oldtimer  dd 0                  ; old INT 8 handler
ticks     dw 0                  ; +1 every timer tick (30 per second)
lasttick  dw 0                  ; last tick used by the main loop
tickacc   dw 0                  ; when to call the old timer handler
keys      times 128 db 0        ; key table: 1 = key held down
lastkey   db 0                  ; last key pressed (for menus)
state     dw ST_TITLE
menusel   dw 0                  ; 0 = START GAME, 1 = EXIT
frame     dw 0                  ; frame counter for animations
timer     dw 0                  ; timer of the current state
camx      dw 0                  ; camera x (world x of the left edge)
scorelo   dw 0                  ; 32-bit score: low word
scorehi   dw 0                  ;               high word
coins     dw 0
lives     dw 3
gtime     dw 300                ; level clock in seconds
secticks  dw 0                  ; ticks of the current second
bonus     dw 0                  ; time bonus of the level
hp        dw 1                  ; 1 = Small Mario, 2 = Super Mario
facing    dw 0                  ; 0 = right, 1 = left
invuln    dw 0                  ; blink time after being hurt
chain     dw 0                  ; stomps without touching the ground
jumplock  db 0                  ; 1 = Space must be released first
touchflag db 0                  ; 1 = flag pole touched
oldy      dw 0                  ; Mario's y in the previous frame
flagx     dw 0                  ; x of the flag pole
hidehero  dw 0                  ; 1 = Mario is not drawn
popx      dw 0                  ; coin popping out of a "?" block
popy      dw 0
poptime   dw 0
hero      times ESIZE db 0      ; Mario's record
enemies   times MAXEN*ESIZE db 0  ; Goombas, Koopas, shells, mushrooms
font      times 1024 db 0       ; copy of the BIOS 8x8 font
map       times MAP_W*MAP_H db 0  ; working copy of the level

; ======================= tables =================================
updtab    dw TitleUpd, PlayUpd, PauseUpd, DyingUpd
          dw LostUpd, WinUpd, EnterUpd, EnterUpd
drawtab   dw TitleDraw, DrawGame, PauseDraw, DrawGame
          dw LostDraw, DrawGame, DoneDraw, OverDraw
chainpts  dw 100, 200, 400, 500, 800, 1000, 2000, 4000, 5000, 8000
flagpts   dw 5000, 5000, 5000, 5000, 2000, 800, 400, 400, 100, 100
tilechars db '.#B?ME[]{}So|^'   ; map letter -> tile code 0..13
tilespr   dw 0, spr_ground, spr_brick, spr_qblock, spr_qblock, spr_empty
          dw spr_pipetop, spr_pipetop, spr_pipe, spr_pipe, spr_stair
          dw spr_coin, spr_pole, spr_top
tilemir   db 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0
enspr     dw 0, spr_goomba, spr_koopa, spr_shell, spr_flat, spr_mush
herospr   dw spr_mstand, spr_mrun, spr_mjump, spr_sstand, spr_srun, spr_sjump

; enemy start table: type, x (all stand on the ground, row 9)
enstart   dw EN_GOOMBA, 192
          dw EN_GOOMBA, 480
          dw EN_GOOMBA, 512
          dw EN_KOOPA, 544
          dw EN_GOOMBA, 688
          dw EN_KOOPA, 736
          dw 0

; palette: colour index (a letter), red, green, blue (0 to 63)
paltab    db 'C', 23, 36, 63     ; sky blue
          db 'K', 0, 0, 0        ; black
          db 'W', 63, 63, 63     ; white
          db 'R', 54, 10, 4      ; red
          db 'S', 63, 44, 30     ; skin
          db 'B', 36, 20, 6      ; brown
          db 'b', 18, 8, 2       ; dark brown
          db 'O', 52, 28, 10     ; orange
          db 'Y', 63, 52, 8      ; yellow
          db 'y', 46, 28, 2      ; dark yellow
          db 'G', 10, 44, 10     ; green
          db 'g', 2, 24, 2       ; dark green
          db 'l', 36, 60, 30     ; light green
          db 'U', 10, 18, 54     ; blue
          db 'L', 46, 46, 46     ; light grey
          db 'D', 22, 22, 22     ; dark grey
          db 0

; ======================= texts and screen layouts ===============
s_title1  db 'S U P E R   M A R I O', 0
s_title2  db 'E N G I N E', 0
s_start   db 'START GAME', 0
s_exit    db 'EXIT', 0
s_team1   db 'FIRZAM AHMED      25F-0624', 0
s_team2   db 'UMM E AIMAN       25F-0608', 0
s_team3   db 'MAIMOONA NOREEN   25F-0812', 0
s_help    db 'UP/DOWN: MOVE    ENTER: SELECT', 0
s_hud     db 'SCORE   COINS  WORLD  TIME LIVES  HP', 0
s_world   db '1-1', 0
s_world1  db 'WORLD 1-1', 0
s_x       db 'x', 0
s_paused  db 'PAUSED', 0
s_phelp   db 'P:RESUME  ESC:TITLE', 0
s_over    db 'GAME OVER', 0
s_final   db 'FINAL SCORE', 0
s_enter   db 'PRESS ENTER', 0
s_done    db 'LEVEL COMPLETE!', 0
s_score   db 'SCORE', 0
s_coins   db 'COINS', 0
s_timel   db 'TIME LEFT', 0
s_bonus   db 'TIME BONUS (x50)', 0

; each item: x, y, colour, string or variable, digits (0 = string)
title_list dw 76, 26, YELLOW, s_title1, 0
          dw 116, 48, WHITE, s_title2, 0
          dw 56, 114, BLACK, s_team1, 0
          dw 56, 124, BLACK, s_team2, 0
          dw 56, 134, BLACK, s_team3, 0
          dw 40, 192, BLACK, s_help, 0
          dw -1
hud_list  dw 8, 0, WHITE, s_hud, 0
          dw 8, 8, WHITE, scorelo, 6
          dw 72, 8, WHITE, s_x, 0
          dw 80, 8, WHITE, coins, 2
          dw 136, 8, WHITE, s_world, 0
          dw 184, 8, WHITE, gtime, 3
          dw 224, 8, WHITE, s_x, 0
          dw 232, 8, WHITE, lives, 2
          dw -1
pause_list dw 136, 86, YELLOW, s_paused, 0
          dw 84, 102, WHITE, s_phelp, 0
          dw -1
lost_list dw 124, 70, WHITE, s_world1, 0
          dw 152, 96, WHITE, s_x, 0
          dw 168, 96, WHITE, lives, 2
          dw -1
done_list dw 100, 44, YELLOW, s_done, 0
          dw 56, 72, WHITE, s_score, 0
          dw 208, 72, WHITE, scorelo, 6
          dw 56, 88, WHITE, s_coins, 0
          dw 240, 88, WHITE, coins, 2
          dw 56, 104, WHITE, s_timel, 0
          dw 232, 104, WHITE, gtime, 3
          dw 56, 120, WHITE, s_bonus, 0
          dw 216, 120, WHITE, bonus, 5
          dw 116, 148, YELLOW, s_enter, 0
          dw -1
over_list dw 124, 76, RED, s_over, 0
          dw 72, 100, WHITE, s_final, 0
          dw 192, 100, WHITE, scorelo, 6
          dw 116, 120, YELLOW, s_enter, 0
          dw -1

; ======================= level map (60 x 12) ====================
; . sky  # ground  B brick  ? coin block  M mushroom block  E empty
; [ ] pipe top  { } pipe body  S stair  o coin  | ^ flag pole
map_orig:
db '............................................................'
db '............................................................'
db '..............................?........................^....'
db '.......................................................|....'
db '............................oo.o.......................|....'
db '.......................................................|....'
db '.....?..BMB?B...............BBBB..........M.?......S...|....'
db '....................oo..[]........................SS...|....'
db '...............[].......{}...........ooo.........SSS...|....'
db '...............{}.......{}....................ooSSSS...S....'
db '####################..###############...####################'
db '####################..###############...####################'

; ======================= sprites ================================
; one letter = one pixel colour (see paltab), '.' = transparent
spr_start:
spr_mstand:
db '.....RRRRR......'
db '....RRRRRRRRR...'
db '....BBBSSKS.....'
db '...BSBSSSKSSS...'
db '...BSBBSSSKSSS..'
db '...BBSSSSKKKK...'
db '.....SSSSSSS....'
db '....RRURRR......'
db '...RRRURRURRR...'
db '..RRRRUUUURRRR..'
db '..SSRUYUUYURSS..'
db '..SSSUUUUUUSSS..'
db '..SSUUUUUUUUSS..'
db '....UUU..UUU....'
db '...BBB....BBB...'
db '..BBBB....BBBB..'
spr_mrun:
db '.....RRRRR......'
db '....RRRRRRRRR...'
db '....BBBSSKS.....'
db '...BSBSSSKSSS...'
db '...BSBBSSSKSSS..'
db '...BBSSSSKKKK...'
db '.....SSSSSSS....'
db '....RRRRUR..S...'
db '..SSRRRRUURSSS..'
db '..SSSRRUUUURSS..'
db '..SS.UUUYUUU....'
db '.....UUUUUUUU...'
db '....UUUUUUUUUU..'
db '...BBUUU..UUBB..'
db '..BBBB.....BBB..'
db '...........BB...'
spr_mjump:
db '.............SSS'
db '......RRRRR..SSS'
db '.....RRRRRRRRRSS'
db '.....BBBSSKS.RRR'
db '....BSBSSSKSSRRR'
db '....BSBBSSSKSSSR'
db '....BBSSSSKKKKR.'
db '......SSSSSSSR..'
db '..RRRRRURRRUR...'
db '.RRRRRRRUUURR..B'
db 'SSRRRRRUYUUYU.BB'
db 'SSS..UUUUUUUUUBB'
db '.S.BUUUUUUUUUUBB'
db '..BBBUUUUUUUUUBB'
db '.BBBUUUUUUU.....'
db '.B..UUUU........'
; Super Mario: 16 x 32 sprites
spr_sstand:
db '.....RRRRRR.....'
db '....RRRRRRRRRR..'
db '....RRRRRRRRRRR.'
db '....BBBSSSKS....'
db '...BSSBSSSKSSS..'
db '...BSSBBSSSKSSS.'
db '...BBSSSSSKKKKK.'
db '...BBSSSSSSKKKK.'
db '.....SSSSSSSSS..'
db '......SSSSSS....'
db '....RRRURRRR....'
db '..RRRRRURRRURR..'
db '.RRRRRRUUUURRRR.'
db 'RRRRRRRUYUYURRRR'
db 'RRRRRRUUUUUUURRR'
db 'SSRRRUUUUUUUURSS'
db 'SSSRUUUUUUUUURSS'
db 'SSSSUUUUUUUUUSSS'
db 'SSS.UUUUUUUUU.SS'
db '...UUUUUUUUUUU..'
db '..UUUUUUUUUUUUU.'
db '..UUUUUU.UUUUUU.'
db '..UUUUU...UUUUU.'
db '..UUUUU...UUUUU.'
db '..UUUU.....UUUU.'
db '..UUUU.....UUUU.'
db '..UUUU.....UUUU.'
db '...UUU.....UUU..'
db '..BBBB.....BBBB.'
db '.BBBBB.....BBBBB'
db 'BBBBBB.....BBBBB'
db 'BBBBB.......BBBB'
spr_srun:
db '.....RRRRRR.....'
db '....RRRRRRRRRR..'
db '....RRRRRRRRRRR.'
db '....BBBSSSKS....'
db '...BSSBSSSKSSS..'
db '...BSSBBSSSKSSS.'
db '...BBSSSSSKKKKK.'
db '...BBSSSSSSKKKK.'
db '.....SSSSSSSSS..'
db '......SSSSSS....'
db '....RRRRURRR....'
db '...RRRRRURRRR...'
db '..RRRRRRUURRRR..'
db '..RRRRRUYUURRRSS'
db '..RRRRUUUUUURSSS'
db '...RRRUUUUUUUSSS'
db '...SSSUUUUUUUSS.'
db '..SSSSUUUUUUUU..'
db '..SSS.UUUUUUUU..'
db '.....UUUUUUUUUU.'
db '....UUUUUUUUUUUU'
db '...UUUUUU..UUUUU'
db '..UUUUUU....UUUU'
db '.UUUUUU......UUU'
db '.UUUUU.......UUU'
db 'UUUUU........UUU'
db 'UUUU.........BBB'
db 'BBB..........BBB'
db 'BBBB.........BBB'
db 'BBBBB.........BB'
db '.BBBB...........'
db '..BB............'
spr_sjump:
db '..............SS'
db '.....RRRRRR..SSS'
db '....RRRRRRRRRSSS'
db '....RRRRRRRRRRSS'
db '....BBBSSSKS.RRR'
db '...BSSBSSSKSSRRR'
db '...BSSBBSSSKSSRR'
db '...BBSSSSSKKKKR.'
db '...BBSSSSSSKKKR.'
db '.....SSSSSSSSR..'
db '..RRRRRSSSSRR...'
db '.RRRRRRURRRUR...'
db 'RRRRRRRUUUURR...'
db 'RRRRRRUYUUYU....'
db 'SSRRRUUUUUUU....'
db 'SSSRUUUUUUUUU...'
db 'SSS.UUUUUUUUUU..'
db '...UUUUUUUUUUUU.'
db '..UUUUUUUUUUUUUB'
db '..UUUUUU..UUUUBB'
db '.UUUUUU....UUUBB'
db '.UUUUU.....UUBBB'
db 'BUUUU.......BBBB'
db 'BBUU........BBB.'
db 'BBB.............'
db 'BBBB............'
db '.BBB............'
times 5*16 db '.'
spr_goomba:
db '......BBBB......'
db '.....BBBBBB.....'
db '....BBBBBBBB....'
db '...BBBBBBBBBB...'
db '..BKKBBBBBBKKB..'
db '.BBBWKKBBKKWBBB.'
db '.BBBWKWBBWKWBBB.'
db 'BBBBWWWBBWWWBBBB'
db 'BBBBBBBBBBBBBBBB'
db 'BBBBBBBBBBBBBBBB'
db '.BBBBSSSSSSBBBB.'
db '.....SSSSSS.....'
db '....SSSSSSSSKK..'
db '..KKKSSSSSSKKKK.'
db '.KKKKKSSSSKKKKK.'
db '..KKKKK...KKKK..'
spr_flat:
times 10*16 db '.'
db '....BBBBBBBB....'
db '..BBKKBBBBKKBB..'
db '.BBBWWBBBBWWBBB.'
db 'BBBBBBBBBBBBBBBB'
db '..SSSSSSSSSSSS..'
db '.KKKKK....KKKKK.'
spr_koopa:
db '.YYY............'
db 'YYWKY...........'
db 'YYKKY...........'
db 'YYYYY...........'
db '.YYYY....GGGG...'
db '..YYY...GGWGGG..'
db '...YY..GGWGGWGG.'
db '...YY.GWGGGGGWG.'
db '...YYGWWGGGGWWG.'
db '....YGWGGWWGGWG.'
db '....YWWWWWWWWWW.'
db '...WYYWWWWWWWW..'
db '..YYYYYW..YYYY..'
db '..YYYY.....YYYY.'
db '.WWWW.....WWWW..'
db '.WWWW....WWWWW..'
spr_shell:
times 5*16 db '.'
db '.....GGGGGG.....'
db '...GGWGGGGWGG...'
db '..GWGGWWWWGGWG..'
db '.GWGGWGGGGWGGWG.'
db '.GWGWGGGGGGWGWG.'
db '.GWWWWWWWWWWWWG.'
db 'WWWWWWWWWWWWWWWW'
db '.YYYYYYYYYYYYYY.'
db '..YYYYYYYYYYYY..'
db '...WWWWWWWWWW...'
db '................'
spr_mush:
db '.....RRRRRR.....'
db '...RRWWWRRRRR...'
db '..RWWWWWRRRWWR..'
db '.RRWWWWWRRRWWWR.'
db '.RRRWWWRRRRRWWR.'
db 'RRRRRRRRRRRRRRRR'
db 'RRWWWRRRRRRWWWRR'
db 'RWWWWWRRRRWWWWWR'
db 'RWWWWWRRRRWWWWWR'
db '.RWWWRRRRRRWWWR.'
db '..KSSSSSSSSSSK..'
db '...SSSKSSKSSS...'
db '...SSSKSSKSSS...'
db '...SSSSSSSSSS...'
db '....SSSSSSSS....'
db '.....SSSSSS.....'
spr_coin:
db '................'
db '......YYYY......'
db '.....YYYYYY.....'
db '....YYWWYYYy....'
times 8 db '....YWYYYYYy....'
db '....YYYYYYyy....'
db '.....YyyyyY.....'
db '......YYYY......'
db '................'
spr_ground:
db 'SOOOOOOOObSOOOOb'
db 'OOOOOOOOObOOOOOb'
db 'OOOOOOOOObOOOOOb'
db 'OOOOOOOOObOOOOOb'
db 'OOOOOOOOObbOOOOb'
db 'OOOOOOOOObSbbOOb'
db 'bOOOOOOOObSOObbb'
db 'SbbOOOOOObSOOOOb'
db 'SOObbbbbbbSOOOOb'
db 'SOOOOOOOObSOOOOb'
db 'SOOOOOOOObSOOOOb'
db 'SOOOOOOOObbOOOOb'
db 'SOOOOOOObSbbOOOb'
db 'SOOOOOObbSOObbbb'
db 'SOOOOObbSOOOOOOb'
db 'bbbbbbbSbbbbbbbb'
spr_brick:
db 'bbbbbbbbbbbbbbbb'
db 'OOOOOOObOOOOOOOb'
db 'OOOOOOObOOOOOOOb'
db 'OOOOOOObOOOOOOOb'
db 'bbbbbbbbbbbbbbbb'
db 'OOObOOOOOOObOOOO'
db 'OOObOOOOOOObOOOO'
db 'OOObOOOOOOObOOOO'
db 'bbbbbbbbbbbbbbbb'
db 'OOOOOOObOOOOOOOb'
db 'OOOOOOObOOOOOOOb'
db 'OOOOOOObOOOOOOOb'
db 'bbbbbbbbbbbbbbbb'
db 'OOObOOOOOOObOOOO'
db 'OOObOOOOOOObOOOO'
db 'OOObOOOOOOObOOOO'
spr_qblock:
db 'bbbbbbbbbbbbbbbb'
db 'bYYYYYYYYYYYYYYb'
db 'bYbYYYYYYYYYYbYb'
db 'bYYYYbbbbbYYYYYb'
db 'bYYYbbYYYbbYYYYb'
db 'bYYYbbYYYbbYYYYb'
db 'bYYYYYYYYbbYYYYb'
db 'bYYYYYYYbbYYYYYb'
db 'bYYYYYYbbYYYYYYb'
db 'bYYYYYYbbYYYYYYb'
db 'bYYYYYYYYYYYYYYb'
db 'bYYYYYYbbYYYYYYb'
db 'bYYYYYYbbYYYYYYb'
db 'bYbYYYYYYYYYYbYb'
db 'bYYYYYYYYYYYYYYb'
db 'bbbbbbbbbbbbbbbb'
spr_empty:
db 'bbbbbbbbbbbbbbbb'
db 'bBBBBBBBBBBBBBBb'
db 'bBbBBBBBBBBBBbBb'
times 10 db 'bBBBBBBBBBBBBBBb'
db 'bBbBBBBBBBBBBbBb'
db 'bBBBBBBBBBBBBBBb'
db 'bbbbbbbbbbbbbbbb'
spr_stair:
db 'SOOOOOOOOOOOOOOb'
db 'OSOOOOOOOOOOOObb'
db 'OOSOOOOOOOOOObbb'
db 'OOOSSSSSSSSSbbbb'
times 8 db 'OOOSOOOOOOOObbbb'
db 'OOOSbbbbbbbbSbbb'
db 'OOSbbbbbbbbbbSbb'
db 'OSbbbbbbbbbbbbSb'
db 'Sbbbbbbbbbbbbbbb'
spr_pipetop:
db 'KKKKKKKKKKKKKKKK'
times 14 db 'KgllGGGGGGGGGGGG'
db 'KKKKKKKKKKKKKKKK'
spr_pipe:
times 16 db 'CCKgllGGGGGGGGGG'
spr_pole:
times 16 db '.......LL.......'
spr_top:
db '......gggg......'
db '.....gGGGGg.....'
db '.....gGGGGg.....'
db '......gggg......'
db 'WWWWWWWLL.......'
db '.WWWWWWLL.......'
db '..WWGWWLL.......'
db '...WGGWLL.......'
db '....WWWLL.......'
db '.....WWLL.......'
db '......WLL.......'
times 5 db '.......LL.......'
spr_end:
