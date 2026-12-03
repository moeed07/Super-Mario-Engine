        cpu     8086
        bits    16
        org     100h
%ifdef AUDIT_TEST
        jmp     TestMain               ; test builds only; absent from MARIO.COM
%endif

; ------------------------------------------------------------ constants
SCRW        equ 320
SCRH        equ 200
TILE        equ 16
LVLW        equ 60                      ; level width  in tiles
LVLH        equ 12                      ; level height in tiles
CAM_MAX     equ (LVLW*TILE-SCRW)        ; 640 : last camera position
MARIO_MAXX  equ (LVLW*TILE-TILE)        ; 944 : right end of the level
FPS         equ 30
TIMER_DIV   equ 39772                   ; 1193182 / 30 Hz
SPRN        equ 26                      ; number of 16x16 sprites
PALN        equ 18                      ; palette entries we program

; scan codes (Appendix A.3)
K_ESC   equ 01h
K_T     equ 14h
K_P     equ 19h
K_ENTER equ 1Ch
K_SHIFT equ 2Ah
K_SPACE equ 39h
K_UP    equ 48h
K_LEFT  equ 4Bh
K_RIGHT equ 4Dh
K_DOWN  equ 50h

; physics (8.8 fixed point, Appendix A.5)
ACC     equ 0020h                       ; walk acceleration
BRAKE   equ 0040h                       ; braking against the motion
FRIC    equ 0010h
MAXWALK equ 0180h
MAXRUN  equ 0280h
GRAV    equ 0040h
JUMPV   equ 0FA80h                      ; -5.5
JUMPCUT equ 0FE00h                      ; -2.0
MAXFALL equ 0400h
STOMPV  equ 0FD00h                      ; -3.0
STOMPVH equ 0FC00h                      ; -4.0  (jump key held)
DEATHV  equ 0FB00h                      ; -5.0  (death hop, ~50 px)
SPD_GOOMBA equ 0080h
SPD_KOOPA  equ 00C0h
SPD_SHELL  equ 0300h
SPD_MUSH   equ 0100h
INVULN     equ 60                       ; 2 s of frames
DEATH_FRAMES equ 45                     ; 1.5 s
LIFELOST_FRAMES equ 60                  ; 2 s

; game states
ST_TITLE equ 0
ST_PLAY  equ 1
ST_PAUSE equ 2
ST_DYING equ 3
ST_LIFE  equ 4
ST_WIN   equ 5
ST_DONE  equ 6
ST_OVER  equ 7
ST_EXIT  equ 8

; entity record (16 bytes)
E_TYPE  equ 0
E_STATE equ 1
E_X     equ 2                           ; word, world pixels
E_Y     equ 4                           ; word, top pixel
E_VY    equ 6                           ; word, 8.8
E_DIR   equ 8                           ; 0 = right, 1 = left
E_XF    equ 9                           ; x fraction
E_TIMER equ 10                          ; word
E_YF    equ 12                          ; y fraction
ESIZE   equ 16
ENTN    equ 16                          ; 8 level enemies + 8 dynamic slots
ENTDYN  equ 8                           ; first dynamic record

ET_GOOMBA equ 1
ET_KOOPA  equ 2
ET_MUSH   equ 3
ET_POP    equ 4                         ; coin popping out of a "?" block

ES_WAIT  equ 0
ES_WALK  equ 1
ES_FLAT  equ 2
ES_SHELL equ 3
ES_SLIDE equ 4

; ------------------------------------------------------------ macros
; PUSHI(value): 8086-safe stack argument; preserves AX, BP and FLAGS.
; Used for constants and drawing macro arguments (never BP-relative operands).
%macro PUSHI 1
        push    ax
        push    bp
        mov     bp,sp
        mov     ax,%1
        xchg    ax,[bp+2]
        pop     bp
%endmacro

%macro IFHIT 2                          ; IFHIT scancode,label : key was pressed
        cmp     byte [hits+%1],0
        jne     short $+5
        jmp     near %%no
        mov     byte [hits+%1],0
        jmp     %2
%%no:
%endmacro

%macro FILL 5                           ; x,y,w,h,colour
        PUSHI   %1
        PUSHI   %2
        PUSHI   %3
        PUSHI   %4
        PUSHI   %5
        push    ds
        call    FillRect
%endmacro
%macro TEXT 5                           ; x,y,string,colour,scale
        PUSHI   %1
        PUSHI   %2
        PUSHI   %3
        PUSHI   %4
        PUSHI   %5
        push    ds
        call    DrawString
%endmacro
%macro NUM 7                            ; x,y,lo,hi,digits,colour,scale
        PUSHI   %1
        PUSHI   %2
        PUSHI   %3
        PUSHI   %4
        PUSHI   %5
        PUSHI   %6
        PUSHI   %7
        push    ds
        call    DrawNum
%endmacro
%macro BOX 6                            ; x,y,w,h,border,fill
        PUSHI   %1
        PUSHI   %2
        PUSHI   %3
        PUSHI   %4
        PUSHI   %5
        PUSHI   %6
        push    ds
        call    DrawBox
%endmacro

; =====================================================================
;  MODULE 1 : program entry
; =====================================================================
start:
        cld
        mov     ah,4Ah                  ; shrink our block to 64 KB ...
        mov     bx,1000h
        int     21h
        jnc     short $+5
        jmp     near fail_mem
        mov     ah,48h                  ; ... and allocate the frame buffer
        mov     bx,0FA0h                ; 0FA0h paragraphs = 64000 bytes
        int     21h
        jnc     short $+5
        jmp     near fail_mem
        mov     [fbseg],ax
        push    ds
        call    InitData
        mov     ax,0013h                ; VGA mode 13h
        int     10h
        push    ds
        call    SetPalette
        push    ds
        call    HookInts
        push    ds
        call    GoTitle
mainloop:
        push    ds
        call    WaitTick                ; 1. wait for the next timer tick
        mov     bl,[state]
        xor     bh,bh
        shl     bx,1
        push    ds
        call    word [statetab+bx]      ; jump table indexed by state
        cmp     byte [state],ST_EXIT
        jne     short $+5
        jmp     near Shutdown
        mov     ax,[ticks]
        cmp     ax,[lasttick]
        je     short $+5
        jmp     near mainloop          ; consume every pending simulation tick
        push    ds
        call    RenderState            ; draw once after catching up
        jmp     mainloop

fail_mem:
        mov     dx,s_memfail
        mov     ah,9
        int     21h
        mov     ax,4C01h
        int     21h

; ---------------------------------------------------------------------
; Shutdown : restore timer rate, both vectors, text mode, return to DOS.
; Single exit path used by every way of leaving the game.
; ---------------------------------------------------------------------
Shutdown:
        push    ds
        call    RestoreHardware
        mov     ax,0003h                ; text mode
        int     10h
        mov     ax,4C00h
        int     21h

; ---------------------------------------------------------------------
; InitData : convert text sprites/map to palette indices / tile codes,
;            copy the BIOS 8x8 font into our data, build working map.
; ---------------------------------------------------------------------
InitData:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        push    es
        ; sprites: letters -> palette index (in place)
        mov     si,Sprites
        mov     cx,SPRN*256
.s:     lodsb
        mov     di,sprchars
        push    cx
        mov     cx,PALN
        repne   scasb
        mov     al,PALN-1
        sub     al,cl                   ; index = PALN-1-cx
        pop     cx
        mov     [si-1],al
        loop    $+4
        jmp     short $+5
        jmp     near .s
        ; map: letters -> tile codes (in place)
        mov     si,orgmap
        mov     cx,LVLW*LVLH
.m:     lodsb
        mov     di,mapchars
        push    cx
        mov     cx,16
        repne   scasb
        mov     al,15
        sub     al,cl
        pop     cx
        mov     [si-1],al
        loop    $+4
        jmp     short $+5
        jmp     near .m
        ; BIOS 8x8 font (chars 0..127) -> fontbuf
        mov     ax,1130h
        mov     bh,3
        int     10h                     ; ES:BP -> font
        push    ds
        push    es
        pop     ds
        mov     si,bp
        push    cs
        pop     es
        mov     di,fontbuf
        mov     cx,512
        rep     movsw
        pop     ds
        pop     es
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; ---------------------------------------------------------------------
; SetPalette : program DAC registers 0..PALN-1 (INT 10h AX=1012h)
; ---------------------------------------------------------------------
SetPalette:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        mov     ax,1012h
        xor     bx,bx
        mov     cx,PALN
        mov     dx,palette
        int     10h
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; =====================================================================
;  MODULE 5 : frame buffer operations
; =====================================================================
; ClearFB : block-fill the frame buffer with the sky colour (REP STOSW)
ClearFB:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di

        push    es
        push    di
        push    cx
        push    ax
        mov     es,[fbseg]
        xor     di,di
        mov     ax,0101h
        mov     cx,32000
        rep     stosw
        pop     ax
        pop     cx
        pop     di
        pop     es
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; Present : block-move the frame buffer to video memory (REP MOVSW)
Present:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di

        push    ax
        push    ds
        push    es
        push    si
        push    di
        push    cx
        mov     ds,[fbseg]
        mov     ax,0A000h
        mov     es,ax
        xor     si,si
        xor     di,di
        mov     cx,32000
        rep     movsw
        pop     cx
        pop     di
        pop     si
        pop     es
        pop     ds
        pop     ax
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; =====================================================================
;  MODULE 2 : drawing primitives (all draw into the frame buffer)
; =====================================================================
; PutPixel(x, y, colour)           stack: x,y,colour       ret 8
PutPixel:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        push    ax
        push    bx
        push    di
        push    es
        mov     ax,[bp+12]
        cmp     ax,SCRW
        jb     short $+5
        jmp     near .o
        mov     bx,[bp+10]
        cmp     bx,SCRH
        jb     short $+5
        jmp     near .o
        mov     di,bx
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1                    ; y*64
        shl     bx,1
        shl     bx,1
        shl     bx,1
        shl     bx,1
        shl     bx,1
        shl     bx,1
        shl     bx,1
        shl     bx,1                    ; y*256
        add     di,bx                   ; y*320
        add     di,ax
        mov     es,[fbseg]
        mov     al,[bp+8]
        mov     [es:di],al
.o:     pop     es
        pop     di
        pop     bx
        pop     ax
        pop     bp
        pop     ds
        ret     8

; FillRect(x, y, w, h, colour)     clips on every edge       ret 12
FillRect:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        push    es
        mov     es,[fbseg]
        mov     ax,[bp+16]              ; x
        mov     bx,[bp+12]               ; w
        test    ax,ax
        js     short $+5
        jmp     near .xl
        add     bx,ax
        xor     ax,ax
.xl:    mov     dx,ax
        add     dx,bx
        cmp     dx,SCRW
        jg     short $+5
        jmp     near .xr
        mov     bx,SCRW
        sub     bx,ax
.xr:    test    bx,bx
        jg     short $+5
        jmp     near .done
        mov     dx,[bp+14]              ; y
        mov     cx,[bp+10]               ; h
        test    dx,dx
        js     short $+5
        jmp     near .yt
        add     cx,dx
        xor     dx,dx
.yt:    mov     si,dx
        add     si,cx
        cmp     si,SCRH
        jg     short $+5
        jmp     near .yb
        mov     cx,SCRH
        sub     cx,dx
.yb:    test    cx,cx
        jg     short $+5
        jmp     near .done
        mov     di,dx
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        mov     si,dx
        shl     si,1
        shl     si,1
        shl     si,1
        shl     si,1
        shl     si,1
        shl     si,1
        shl     si,1
        shl     si,1
        add     di,si
        add     di,ax
        mov     al,[bp+8]
.row:   push    cx
        push    di
        mov     cx,bx
        rep     stosb
        pop     di
        add     di,SCRW
        pop     cx
        loop    $+4
        jmp     short $+5
        jmp     near .row
.done:  pop     es
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     bp
        pop     ds
        ret     12

; DrawBox(x, y, w, h, border, fill)   2-pixel border              ret 14
DrawBox:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        push    ax
        push word [bp+18]
        push word [bp+16]
        push word [bp+14]
        push word [bp+12]
        push word [bp+10]
        push    ds
        call    FillRect
        mov     ax,[bp+18]
        add     ax,2
        push    ax
        mov     ax,[bp+16]
        add     ax,2
        push    ax
        mov     ax,[bp+14]
        sub     ax,4
        push    ax
        mov     ax,[bp+12]
        sub     ax,4
        push    ax
        push word [bp+8]
        push    ds
        call    FillRect
        pop     ax
        pop     bp
        pop     ds
        ret     14

; =====================================================================
;  MODULE 4 : sprites
;  DrawSprite(x, y, address, flags)                              ret 10
;   flags bit0 = mirror horizontally, bit1 = opaque (fast REP MOVSB)
;   colour 0 is transparent otherwise.  Clips at all four edges.
; =====================================================================
DrawSprite:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        sub     sp,10                   ; locals: -2 cstart -4 count -6 sx -8 rowptr -10 rows
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        push    es
        mov     es,[fbseg]
        mov     ax,[bp+14]              ; x
        xor     cx,cx                   ; first visible column
        test    ax,ax
        js     short $+5
        jmp     near .xp
        mov     cx,ax
        neg     cx
.xp:    mov     dx,SCRW
        sub     dx,ax
        cmp     dx,16
        jg     short $+5
        jmp     near .ce
        mov     dx,16
.ce:    sub     dx,cx                   ; visible column count
        jg     short $+5
        jmp     near .done
        mov     [bp-2],cx
        mov     [bp-4],dx
        add     ax,cx
        mov     [bp-6],ax               ; first screen x
        mov     ax,[bp+10]
        mov     [bp-8],ax
        mov     word [bp-10],16
        mov     bx,[bp+12]               ; y
.row:   test    bx,bx
        jns     short $+5
        jmp     near .nextrow
        cmp     bx,SCRH
        jl     short $+5
        jmp     near .done
        mov     di,bx
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        mov     ax,bx
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     di,ax
        add     di,[bp-6]
        mov     si,[bp-8]
        mov     cx,[bp-4]
        test    word [bp+8],1
        jz     short $+5
        jmp     near .mir
        add     si,[bp-2]
        test    word [bp+8],2
        jnz     short $+5
        jmp     near .trn
        rep     movsb
        jmp     .nextrow
.trn:   lodsb
        test    al,al
        jnz     short $+5
        jmp     near .t1
        mov     [es:di],al
.t1:    inc     di
        loop    $+4
        jmp     short $+5
        jmp     near .trn
        jmp     .nextrow
.mir:   add     si,15
        sub     si,[bp-2]
.m1:    mov     al,[si]
        dec     si
        test    al,al
        jnz     short $+5
        jmp     near .m2
        mov     [es:di],al
.m2:    inc     di
        loop    $+4
        jmp     short $+5
        jmp     near .m1
.nextrow:
        add     word [bp-8],16
        inc     bx
        dec     word [bp-10]
        jz     short $+5
        jmp     near .row
.done:  pop     es
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        mov     sp,bp
        pop     bp
        pop     ds
        ret     10

; =====================================================================
;  Text: BIOS 8x8 ROM font copied into fontbuf
; =====================================================================
; DrawChar(x, y, char, colour, scale)                            ret 12
DrawChar:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        sub     sp,4
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        push    es
        mov     es,[fbseg]
        mov     si,[bp+12]
        and     si,7Fh
        shl     si,1
        shl     si,1
        shl     si,1
        add     si,fontbuf
        mov     word [bp-2],8
        mov     dx,[bp+14]              ; y
.rowl:  mov     bl,[si]
        inc     si
        mov     ax,[bp+8]
        mov     [bp-4],ax
.sy:    mov     di,dx
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        mov     ax,dx
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     di,ax
        add     di,[bp+16]
        mov     bh,80h
        mov     cx,8
.col:   test    bl,bh
        jnz     short $+5
        jmp     near .skp
        push    cx
        mov     cx,[bp+8]
        mov     al,[bp+10]
        rep     stosb
        pop     cx
        jmp     .nc
.skp:   add     di,[bp+8]
.nc:    shr     bh,1
        loop    $+4
        jmp     short $+5
        jmp     near .col
        inc     dx
        dec     word [bp-4]
        jz     short $+5
        jmp     near .sy
        dec     word [bp-2]
        jz     short $+5
        jmp     near .rowl
        pop     es
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        mov     sp,bp
        pop     bp
        pop     ds
        ret     12

; DrawString(x, y, address, colour, scale)    zero-terminated     ret 12
DrawString:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        mov     si,[bp+12]
        mov     bx,[bp+16]
.l:     mov     al,[si]
        test    al,al
        jnz     short $+5
        jmp     near .e
        inc     si
        xor     ah,ah
        push    bx
        push word [bp+14]
        push    ax
        push word [bp+10]
        push word [bp+8]
        push    ds
        call    DrawChar
        mov     ax,[bp+8]
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     bx,ax
        jmp     .l
.e:     pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     bp
        pop     ds
        ret     12

; DrawNum(x, y, lo, hi, digits, colour, scale)    32-bit, zero padded
;  Converts by repeated division by 10, pushing remainders, then pops
;  them in reverse order (Module 13).                              ret 16
DrawNum:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        sub     sp,4
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        mov     ax,[bp+16]
        mov     [bp-2],ax               ; lo
        mov     ax,[bp+14]
        mov     [bp-4],ax               ; hi
        mov     cx,[bp+12]
        mov     bx,10
.div:   mov     ax,[bp-4]
        xor     dx,dx
        div     bx
        mov     [bp-4],ax
        mov     ax,[bp-2]
        div     bx                      ; DX:AX / 10, DX = digit
        mov     [bp-2],ax
        push    dx
        loop    $+4
        jmp     short $+5
        jmp     near .div
        mov     cx,[bp+12]
        mov     si,[bp+20]
.pr:    pop     ax
        add     al,'0'
        xor     ah,ah
        push    si
        push word [bp+18]
        push    ax
        push word [bp+10]
        push word [bp+8]
        push    ds
        call    DrawChar
        mov     ax,[bp+8]
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     si,ax
        loop    $+4
        jmp     short $+5
        jmp     near .pr
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        mov     sp,bp
        pop     bp
        pop     ds
        ret     16

; =====================================================================
;  MODULE 3 : level map
; =====================================================================
; GetTile(px, py) -> AX = tile code.  Above/below the map = sky (0),
; left/right of the level = solid ground (1).                    ret 6
GetTile:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        push    bx
        push    cx
        push    dx
        mov     bx,[bp+8]               ; py
        mov     ax,[bp+10]               ; px
        test    bx,bx
        jns     short $+5
        jmp     near .sky
        cmp     bx,192
        jb     short $+5
        jmp     near .sky
        test    ax,ax
        jns     short $+5
        jmp     near .wall
        cmp     ax,LVLW*TILE
        jb     short $+5
        jmp     near .wall
        shr     bx,1
        shr     bx,1
        shr     bx,1
        shr     bx,1                    ; row
        shr     ax,1
        shr     ax,1
        shr     ax,1
        shr     ax,1                    ; column
        mov     cx,ax
        mov     ax,bx
        mov     bx,LVLW
        mul     bx                      ; row*60
        add     ax,cx
        mov     bx,ax
        mov     al,[wrkmap+bx]
        xor     ah,ah
        jmp     .out
.sky:   xor     ax,ax
        jmp     .out
.wall:  mov     ax,1
.out:   pop     dx
        pop     cx
        pop     bx
        pop     bp
        pop     ds
        ret     6

; DrawTileCode(code, x, y)  : draw one map tile                   ret 8
DrawTileCode:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        mov     bx,[bp+12]
        xor     ax,ax
        mov     al,[tilespr+bx]
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     ax,Sprites
        mov     dx,2                    ; opaque ...
        cmp     bx,11
        jae     short $+5
        jmp     near .go
        cmp     bx,13
        jbe     short $+5
        jmp     near .go
        xor     dx,dx                   ; ... except coin and flag pole
.go:    push word [bp+10]
        push word [bp+8]
        push    ax
        push    dx
        push    ds
        call    DrawSprite
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     bp
        pop     ds
        ret     8

; DrawTiles : visible 20 columns + 1 partial, starting at camera_x/16
;             with a pixel offset of camera_x mod 16 (Module 6).
DrawTiles:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    bp
        mov     bp,sp
        sub     sp,4
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        mov     ax,[camx]
        mov     dx,ax
        shr     ax,1
        shr     ax,1
        shr     ax,1
        shr     ax,1
        and     dx,15
        mov     [bp-2],ax               ; first column
        mov     [bp-4],dx               ; pixel offset
        xor     bx,bx
.col:   mov     ax,[bp-2]
        add     ax,bx
        cmp     ax,LVLW
        jl     short $+5
        jmp     near .done
        mov     si,wrkmap+LVLW          ; row 1 (row 0 is the HUD)
        add     si,ax
        mov     di,bx
        shl     di,1
        shl     di,1
        shl     di,1
        shl     di,1
        sub     di,[bp-4]               ; screen x of this column
        mov     cx,1
.row:   mov     al,[si]
        test    al,al
        jnz     short $+5
        jmp     near .nxt
        xor     ah,ah
        push    ax
        push    di
        mov     ax,cx
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        push    ax
        push    ds
        call    DrawTileCode
.nxt:   add     si,LVLW
        inc     cx
        cmp     cx,LVLH
        jae     short $+5
        jmp     near .row
        inc     bx
        cmp     bx,21
        jae     short $+5
        jmp     near .col
.done:  pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        mov     sp,bp
        pop     bp
        pop     ds
        ret     2

; =====================================================================
;  Rendering of the playing field
; =====================================================================
; DrawEnts : every visible entity (-16 < screen_x < 320)
DrawEnts:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        mov     bx,ents
        mov     cx,ENTN
.l:     mov     al,[bx+E_TYPE]
        test    al,al
        jnz     short $+5
        jmp     near .n
        cmp     byte [bx+E_STATE],ES_WAIT
        jne     short $+5
        jmp     near .n
        mov     dx,[bx+E_X]
        sub     dx,[camx]
        cmp     dx,-15
        jge     short $+5
        jmp     near .n
        cmp     dx,SCRW
        jl     short $+5
        jmp     near .n
        xor     di,di
        cmp     al,ET_GOOMBA
        je     short $+5
        jmp     near .k
        mov     si,7
        cmp     byte [bx+E_STATE],ES_FLAT
        je     short $+5
        jmp     near .gw
        mov     si,8
        jmp     .draw
.gw:    test    word [framecnt],8       ; walking animation = mirror
        jnz     short $+5
        jmp     near .draw
        mov     di,1
        jmp     .draw
.k:     cmp     al,ET_KOOPA
        je     short $+5
        jmp     near .m
        mov     si,9
        cmp     byte [bx+E_STATE],ES_WALK
        je     short $+5
        jmp     near .shell
        cmp     byte [bx+E_DIR],0
        je     short $+5
        jmp     near .draw
        mov     di,1
        jmp     .draw
.shell: mov     si,10
        jmp     .draw
.m:     cmp     al,ET_MUSH
        je     short $+5
        jmp     near .p
        mov     si,11
        jmp     .draw
.p:     mov     si,12
.draw:  mov     ax,si
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     ax,Sprites
        push    dx
        push word [bx+E_Y]
        push    ax
        push    di
        push    ds
        call    DrawSprite
.n:     add     bx,ESIZE
        dec     cx
        jz     short $+5
        jmp     near .l
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; DrawMario : pose by state, mirrored when facing left, blinks while
;             invulnerable (drawn on alternate frames only).
DrawMario:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp

        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        cmp     byte [mhide],0
        je     short $+5
        jmp     near .done
        cmp     word [invuln],0
        jne     short $+5
        jmp     near .vis
        test    word [framecnt],1
        jnz     short $+5
        jmp     near .done
.vis:   mov     bx,2                    ; jump pose
        cmp     byte [onground],0
        jne     short $+5
        jmp     near .pose
        xor     bx,bx                   ; stand
        mov     ax,[vx]
        test    ax,ax
        js     short $+5
        jmp     near .a
        neg     ax
.a:     cmp     ax,20h
        jae     short $+5
        jmp     near .pose
        test    word [framecnt],4       ; run / stand alternate = walk cycle
        jnz     short $+5
        jmp     near .pose
        mov     bx,1
.pose:  mov     dx,[mx]
        sub     dx,[camx]
        xor     di,di
        cmp     byte [face],0
        jne     short $+5
        jmp     near .nf
        mov     di,1
.nf:    cmp     word [mh],32
        jne     short $+5
        jmp     near .super
        mov     ax,bx
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     ax,Sprites
        push    dx
        push word [my]
        push    ax
        push    di
        push    ds
        call    DrawSprite
        jmp     .done
.super: push    dx
        push word [my]
        PUSHI   Sprites+3*256
        push    di
        push    ds
        call    DrawSprite
        mov     ax,bx
        add     ax,4
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        shl     ax,1
        add     ax,Sprites
        mov     cx,[my]
        add     cx,16
        push    dx
        push    cx
        push    ax
        push    di
        push    ds
        call    DrawSprite
.done:  pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; DrawWorld : steps 9 of the frame order (clear, tiles, items, hero, HUD)
DrawWorld:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di

        push    ds
        call    ClearFB
        push    ds
        call    DrawTiles
        push    ds
        call    DrawEnts
        push    ds
        call    DrawMario
        push    ds
        call    DrawHUD
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; =====================================================================
;  Screens
; =====================================================================
DrawColorTest:
        ; Last stack input: context segment. Callee removes it and other inputs.
        push    ds
        push    bp
        mov     bp,sp
        mov     ds,[bp+6]
        pop     bp
                          ; Module 2 test (hold T on the title)
        push    ax
        push    cx
        push    dx
        push    bx
        push    bp
        push    si
        push    di
        FILL    0,0,320,200,0
        xor     si,si
.c:     mov     ax,si
        xor     dx,dx
        mov     bx,6
        div     bx                      ; AX = row, DX = column
        mov     bx,dx
        mov     di,ax
        mov     ax,bx
        mov     dx,50
        mul     dx
        add     ax,12
        push    ax
        mov     ax,di
        mov     dx,50
        mul     dx
        add     ax,20
        push    ax
        PUSHI   40
        PUSHI   40
        push    si
        push    ds
        call    FillRect
        inc     si
        cmp     si,PALN
        jae     short $+5
        jmp     near .c
        xor     bx,bx
.px:    push    bx                      ; PutPixel gradient strip
        PUSHI   190
        mov     ax,bx
        and     ax,15
        inc     ax
        push    ax
        push    ds
        call    PutPixel
        inc     bx
        cmp     bx,SCRW
        jae     short $+5
        jmp     near .px
        TEXT    80,172,s_colors,10,1
        pop     di
        pop     si
        pop     bp
        pop     bx
        pop     dx
        pop     cx
        pop     ax
        pop     ds
        ret     2

; Assemble all three sources into one COM program.
%include "player.asm"
%include "gameplay.asm"

; =====================================================================
;  DATA
; =====================================================================
statetab dw StTitle,StPlaying,StPaused,StDying,StLifeLost,StWin,StDone,StOver,StNone

sprchars db ".SrkbdgGyowtuBaRNl"                  ; letter -> palette index
mapchars db ".GBQMEabcdSoFTKD"                    ; letter -> tile code
; tile code -> sprite index
tilespr  db 0,13,14,15,15,16,18,19,20,21,17,12,22,23,24,25

; 6-bit RGB palette
palette:
        db  0, 0, 0        ;  0 black / transparent
        db 20,38,63        ;  1 sky
        db 58, 6, 6        ;  2 red
        db 63,46,28        ;  3 skin
        db 36,20, 6        ;  4 brown
        db 16, 8, 2        ;  5 dark brown
        db  8,44, 8        ;  6 green
        db  2,24, 4        ;  7 dark green
        db 63,56, 6        ;  8 yellow
        db 63,36, 8        ;  9 orange
        db 63,63,63        ; 10 white
        db 52,40,22        ; 11 tan
        db  8,12,56        ; 12 blue
        db 50,16, 6        ; 13 brick
        db 38,38,38        ; 14 grey
        db 34, 8, 4        ; 15 dark red
        db  3, 3,20        ; 16 navy
        db 28,56,28        ; 17 light green

stomptab dw 100,200,400,500,800,1000,2000,4000,5000,8000
; flag points by map row of Mario's feet (rows 0..11)
flagpts  dw 5000,5000,5000,5000,2000,800,400,400,100,100,100,100

; strings
s_score   db "SCORE",0
s_coins   db "COINS",0
s_world   db "WORLD",0
s_time    db "TIME",0
s_lives   db "LIVES",0
s_health  db "HEALTH",0
s_11      db "1-1",0
s_x       db "x",0
s_world11 db "WORLD 1-1",0
s_liveslft db "LIVES LEFT",0
s_title1  db "SUPER MARIO",0
s_title2  db "E N G I N E",0
s_start   db "START GAME",0
s_exit    db "EXIT",0
s_cursor  db ">",0
s_hint    db "ARROWS MOVE  SHIFT RUN  SPACE JUMP",0
s_team    db "25F-0037 | 25F-0030 | 25F-0051",0
s_over    db "GAME OVER",0
s_final   db "FINAL SCORE:",0
s_coinsc  db "COINS:",0
s_timec   db "TIME:",0
s_pressT  db "Press ENTER for the title",0
s_lvl     db "LEVEL COMPLETE!",0
s_tl      db "TIME LEFT",0
s_tb      db "TIME BONUS",0
s_fs      db "FINAL SCORE",0
s_cont    db "Press ENTER to continue",0
s_paused  db "PAUSED",0
s_resume  db "Press P to resume",0
s_x50     db "x 50 =",0
s_plus    db "+",0
s_colors  db "COLOUR TEST (hold T)",0
s_memfail db "Not enough memory.",13,10,"$"

; ---- enemy start table : type, state, x, y, vy, dir, xf, timer, yf, pad
%macro ENT 3                            ; type, column, row-top-y
        db      %1, ES_WAIT
        dw      (%2)*16, %3, 0
        db      0, 0
        dw      0
        db      0
        db      0,0,0
%endmacro
entinit:
        ENT     ET_GOOMBA,14,144
        ENT     ET_GOOMBA,21,144
        ENT     ET_GOOMBA,23,144
        ENT     ET_GOOMBA,29,144
        ENT     ET_GOOMBA,47,144
        ENT     ET_KOOPA,32,144
        ENT     ET_KOOPA,45,144
        times   ENTN*ESIZE-7*ESIZE db 0

; ---- level map : letters are converted to tile codes at start-up
;   . sky  G ground  B brick  Q ?-coin  M ?-mushroom  E empty
;   a b pipe top L/R   c d pipe body L/R   S stair  o coin
;   F pole  T pole top  K castle wall  D castle door
orgmap:
        db "............................................................"      ; row 0
        db "............................................................"      ; row 1
        db "........................................................T..."      ; row 2
        db "........................................................F..."      ; row 3
        db "........................................................F..."      ; row 4
        db "........................................................F..."      ; row 5
        db ".....Q....BMBBB.....ooo......BBBQ.....M........Q....S...F..."      ; row 6: clear takeoff at column 33, clear pit landing at 28
        db "....................SSS..ooo......ab.....oo........SS...F..."      ; row 7
        db "..................ab..............cd........oo....SSS...F.KK"      ; row 8
        db "..................cd..............cd.............SSSS...S.DK"      ; row 9
        db "GGGGGGGGGGGGGGGGGGGGGGGGG...GGGGGGGGGGGGG..GGGGGGGGGGGGGGGGG"      ; row 10
        db "GGGGGGGGGGGGGGGGGGGGGGGGG...GGGGGGGGGGGGG..GGGGGGGGGGGGGGGGG"      ; row 11

; ---- sprites : 16 rows of 16 letters each, converted at start-up
;   0 stand 1 run 2 jump | 3 super top 4-6 super legs stand/run/jump
;   7 goomba 8 flat 9 koopa 10 shell 11 mushroom 12 coin
;   13 ground 14 brick 15 ? 16 empty 17 stair 18-21 pipe 22 pole 23 pole top
;   24 castle 25 door
Sprites:
; sprite 0 : mario_stand
        db "....rrrrrr......"
        db "...rrrrrrrrr...."
        db "...bbbkkbk......"
        db "..bkbkkkbkkk...."
        db "..bkbbkkkbkkk..."
        db "..bbkkkkbbbb...."
        db "....kkkkkkk....."
        db "...rrruurrr....."
        db "..rrrruuuurrrr.."
        db ".rrrruuuuuurrrr."
        db ".kkruyuuuuyurkk."
        db ".kkkuuuuuuuukkk."
        db "..kkuuuuuuuukk.."
        db "....uuu..uuu...."
        db "...bbbb..bbbb..."
        db "..bbbbb..bbbbb.."
; sprite 1 : mario_run
        db "....rrrrrr......"
        db "...rrrrrrrrr...."
        db "...bbbkkbk......"
        db "..bkbkkkbkkk...."
        db "..bkbbkkkbkkk..."
        db "..bbkkkkbbbb...."
        db "....kkkkkkk....."
        db "...rrruurrr....."
        db "..rrrruuuurrrr.."
        db ".rrrruuuuuurrrr."
        db ".kkruyuuuuyurkk."
        db ".kkkuuuuuuuukkk."
        db "..kkuuuuuuuukk.."
        db "...uuuu..uuu...."
        db "..bbbb....bbb..."
        db "bbbb........bbbb"
; sprite 2 : mario_jump
        db "....rrrrrr..kk.."
        db "...rrrrrrrrr.kkk"
        db "...bbbkkbk..rrr."
        db "..bkbkkkbkkk.rr."
        db "..bkbbkkkbkkkrr."
        db "..bbkkkkbbbbrr.."
        db "....kkkkkkkrr..."
        db "..rrrruurrrr...."
        db ".rrrrruuuurrrr.."
        db ".rrrruuuuuurrrr."
        db "..rruyuuuuyurr.."
        db "...kuuuuuuuuk..."
        db "...uuuuuuuuuu..."
        db "..uuuu....uuuu.."
        db ".bbbb......bbbb."
        db ".bbbbb....bbbbb."
; sprite 3 : super_top
        db "....rrrrrr......"
        db "...rrrrrrrrr...."
        db "...bbbkkbk......"
        db "..bkbkkkbkkk...."
        db "..bkbbkkkbkkk..."
        db "..bbkkkkbbbb...."
        db "....kkkkkkk....."
        db "...rrruurrr....."
        db "..rrrruuuurrrr.."
        db ".rrrruuuuuurrrr."
        db ".kkrruuuuuurrkk."
        db ".kkkuuyuuyuukkk."
        db ".kkkuuuuuuuukkk."
        db "..kkuuuuuuuukk.."
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
; sprite 4 : super_bot_stand
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...uuuu..uuuu..."
        db "...bbbb..bbbb..."
        db "..bbbbb..bbbbb.."
        db "..bbbbb..bbbbb.."
        db ".bbbbbb..bbbbbb."
        db ".bbbbbb..bbbbbb."
; sprite 5 : super_bot_run
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
        db "..uuuu....uuuu.."
        db ".uuuu......uuuu."
        db ".uuuu......uuuu."
        db ".uuu........uuu."
        db ".uuu........uuu."
        db ".uuu........uuu."
        db ".uuu........uuu."
        db ".bbb........bbb."
        db ".bbb........bbb."
        db ".bbb........bbb."
        db ".bbbb......bbbb."
        db "bbbbb......bbbbb"
        db "bbbbb......bbbbb"
; sprite 6 : super_bot_jump
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
        db "...uuuuuuuuuu..."
        db "..uuuuu..uuuuu.."
        db ".uuuuu....uuuuu."
        db ".uuuu......uuuu."
        db ".uuuu......uuuu."
        db ".uuuu......uuuu."
        db ".uuuu......uuuu."
        db ".bbbb......bbbb."
        db ".bbbb......bbbb."
        db "bbbbb......bbbbb"
        db "bbbbb......bbbbb"
        db "bbbb........bbbb"
        db "bbbb........bbbb"
        db "bbb..........bbb"
; sprite 7 : goomba
        db "................"
        db "......bbbb......"
        db "....bbbbbbbb...."
        db "...bbbbbbbbbb..."
        db "..bbbbbbbbbbbb.."
        db "..bbwwbbbbwwbb.."
        db ".bbwdwbbbbwdwbb."
        db ".bbwdwbbbbwdwbb."
        db ".bbbbbbbbbbbbbb."
        db ".bbbbbbbbbbbbbb."
        db "..bbbbwwwwbbbb.."
        db "....bwwwwwwb...."
        db "....wwwwwwww...."
        db "...dddd..dddd..."
        db "..ddddd..ddddd.."
        db "..ddddd..ddddd.."
; sprite 8 : goomba_flat
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "...bbbbbbbbbb..."
        db "..bbwdbbbbdwbb.."
        db ".bbbbbbbbbbbbbb."
        db ".bbbbwwwwwwbbbb."
        db "..dddd....dddd.."
        db "..dddd....dddd.."
; sprite 9 : koopa
        db "....yyyy........"
        db "...yyyyyy......."
        db "...ywyyyy......."
        db "...yyyyyy......."
        db "....yyyy.gggg..."
        db "....yyyygggggg.."
        db "...yyyyggGggGg.."
        db "...yyyggGggGgg.."
        db "....yyggGggGgg.."
        db "....yyggggggg..."
        db ".....gggGGggg..."
        db ".....ggggggg...."
        db "....yyyyyyyy...."
        db "....yyyyyyyy...."
        db "...bbbb..bbbb..."
        db "..bbbbb..bbbbb.."
; sprite 10 : shell
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "................"
        db "....gggggggg...."
        db "..gggGgggGgggg.."
        db ".ggGgggGgggGggg."
        db ".gggggggggggggg."
        db ".ggGgggGgggGggg."
        db "..wwwwwwwwwwww.."
        db "..wwwwwwwwwwww.."
        db "...wwwwwwwwww..."
; sprite 11 : mushroom
        db "....rrrrrrrr...."
        db "..rrwwwwwwrrrr.."
        db ".rrrwwwwwwrrrrr."
        db "rrwwwrrrrrwwwrrr"
        db "rrwwwrrrrrwwwrrr"
        db "rrrrrrrrrrrrrrrr"
        db "rrrrrrrrrrrrrrrr"
        db ".rrrrrrrrrrrrrr."
        db "....kkkkkkkk...."
        db "....kdkkkkdk...."
        db "....kdkkkkdk...."
        db "....kkkkkkkk...."
        db "....kkkkkkkk...."
        db ".....kkkkkk....."
        db ".....kkkkkk....."
        db "......kkkk......"
; sprite 12 : coin
        db "................"
        db "......yyyy......"
        db ".....yyyyyy....."
        db ".....yyoyyy....."
        db "....yyyoyyyy...."
        db "....yyyoyyyy...."
        db "....yyyoyyyy...."
        db "....yyyoyyyy...."
        db "....yyyoyyyy...."
        db "....yyyoyyyy...."
        db "....yyyoyyyy...."
        db ".....yyoyyy....."
        db ".....yyyyyy....."
        db "......yyyy......"
        db "................"
        db "................"
; sprite 13 : ground
        db "llllllllllllllll"
        db "gggggggggggggggg"
        db "GGGGGGGGGGGGGGGG"
        db "bbbbbbbbbbbbbbbb"
        db "bbdbbbbbbbbbdbbb"
        db "bbbbbbbbbbbbbbbb"
        db "bbbbbbdbbbbbbbbb"
        db "bdbbbbbbbbbbbdbb"
        db "bbbbbbbbbbdbbbbb"
        db "bbbbbbbbbbbbbbbb"
        db "bbdbbbbbbbbbdbbb"
        db "bbbbbbbbbbbbbbbb"
        db "bbbbbbdbbbbbbbbb"
        db "bdbbbbbbbbbbbdbb"
        db "bbbbbbbbbbdbbbbb"
        db "bbbbbbbbbbbbbbbb"
; sprite 14 : brick
        db "dddddddddddddddd"
        db "BBBBBBBdBBBBBBBd"
        db "BBBBBBBdBBBBBBBd"
        db "BBBBBBBdBBBBBBBd"
        db "dddddddddddddddd"
        db "BBBdBBBBBBBdBBBB"
        db "BBBdBBBBBBBdBBBB"
        db "BBBdBBBBBBBdBBBB"
        db "dddddddddddddddd"
        db "BBBBBBBdBBBBBBBd"
        db "BBBBBBBdBBBBBBBd"
        db "BBBBBBBdBBBBBBBd"
        db "dddddddddddddddd"
        db "BBBdBBBBBBBdBBBB"
        db "BBBdBBBBBBBdBBBB"
        db "BBBdBBBBBBBdBBBB"
; sprite 15 : qblock
        db "dddddddddddddddd"
        db "dooooooooooooood"
        db "doyooooooooooyod"
        db "dooooooooooooood"
        db "doooooddddoooood"
        db "dooooddooddooood"
        db "dooooddooddooood"
        db "doooooooddoooood"
        db "dooooooddooooood"
        db "dooooooddooooood"
        db "dooooooooooooood"
        db "dooooooddooooood"
        db "dooooooooooooood"
        db "doyooooooooooyod"
        db "dooooooooooooood"
        db "dddddddddddddddd"
; sprite 16 : empty
        db "dddddddddddddddd"
        db "dbbbbbbbbbbbbbbd"
        db "dbdbbbbbbbbbbdbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbbbbbbbbbbbbbbd"
        db "dbdbbbbbbbbbbdbd"
        db "dbbbbbbbbbbbbbbd"
        db "dddddddddddddddd"
; sprite 17 : stair
        db "dddddddddddddddd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dttttttttttttttd"
        db "dddddddddddddddd"
; sprite 18 : pipe_tl
        db "GGGGGGGGGGGGGGGG"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "Glllgggggggggggg"
        db "GGGGGGGGGGGGGGGG"
; sprite 19 : pipe_tr
        db "GGGGGGGGGGGGGGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "gggggggggggggGGG"
        db "GGGGGGGGGGGGGGGG"
; sprite 20 : pipe_bl
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
        db "SGGlllgggggggggg"
; sprite 21 : pipe_br
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
        db "gggggggggggggGGS"
; sprite 22 : pole
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
; sprite 23 : pole_top
        db "......llll......"
        db "......llll......"
        db ".......gg......."
        db "......wgg......."
        db ".....wwgg......."
        db "....wwwgg......."
        db "...wwwwgg......."
        db "....wwwgg......."
        db ".....wwgg......."
        db "......wgg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
        db ".......gg......."
; sprite 24 : castle
        db "RRRRRRRdRRRRRRRd"
        db "RRRRRRRdRRRRRRRd"
        db "RRRRRRRdRRRRRRRd"
        db "dddddddddddddddd"
        db "RRRdRRRRRRRdRRRR"
        db "RRRdRRRRRRRdRRRR"
        db "RRRdRRRRRRRdRRRR"
        db "dddddddddddddddd"
        db "RRRRRRRdRRRRRRRd"
        db "RRRRRRRdRRRRRRRd"
        db "RRRRRRRdRRRRRRRd"
        db "dddddddddddddddd"
        db "RRRdRRRRRRRdRRRR"
        db "RRRdRRRRRRRdRRRR"
        db "RRRdRRRRRRRdRRRR"
        db "dddddddddddddddd"
; sprite 25 : door
        db "RRRRRRRRRRRRRRRR"
        db "RRRRR......RRRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"
        db "RRRR........RRRR"

; ---- variables (no initial values needed beyond the ones shown)
fbseg    dw 0
old08    dd 0
old09    dd 0
ticks    dw 0
lasttick dw 0
acc      dw 0
e0flag   db 0
state    db 0
menusel  db 0
framecnt dw 0
; hero
mx       dw 32
mxf      db 0
my       dw 144
myf      db 0
vx       dw 0
vy       dw 0
mh       dw 16
face     db 0
onground db 0
form     db 0
hp       db 1
invuln   dw 0
chain    db 0
jlatch   db 0
growpending db 0
lastdir  db 0
pfeet    dw 0
deathreq db 0
flagfound db 0
flagcol  dw 0
mhide    db 0
camx     dw 0
; game
score    dd 0
prescore dd 0
bonus    dw 0
coins    dw 0
lives    dw 3
timeleft dw 300
secacc   db 0
dtimer   dw 0
stimer   dw 0
wtimer   dw 0
wphase   db 0
keys     times 128 db 0
hits     times 128 db 0
fontbuf  times 1024 db 0
wrkmap   times LVLW*LVLH db 0
ents     times ENTN*ESIZE db 0