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
