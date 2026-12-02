# CPE 2300 traffic light reference for MustyV-Playground.
# Run, click the simulated screen, then press Space. N/E/S/W request walks.
#
# VGA Monitor: one row per approach. Use at least 96 x 72 pixels.
# Devices LED bits: [7:4] W S E N WALK, [3:2] N/S, [1:0] E/W.
# Vehicle codes: 01 red, 10 yellow, 11 green. Startup mask is 0x05.
#
# MustyV counts executed instructions, so seconds below are simulated.
# About 560,000 cycles/frame at 60 fps approximates real seconds.
# Reduce IRQ_PERIOD (keep it a power of two) for faster demos.

.equ FRAMEBUFFER,      0x20000000
.equ PALETTE,          0x21000000
.equ VGA,              0x21001000
.equ PANEL_W,          96
.equ PANEL_H,          72
.equ COLOR_TEXT,       1
.equ COLOR_RED,        2
.equ COLOR_YELLOW,     3
.equ COLOR_GREEN,      4
.equ COLOR_STOP,       5

.equ DEV,              0x40000000
.equ LED,              0x00
.equ TIMER_COMPARE,    0x18
.equ TIMER_CONTROL,    0x1c
.equ TIMER_ACK,        0x20
.equ KEY_QUEUE,        0x2c
.equ IRQ_PERIOD,       4194304
# The FSM uses eight interrupts per simulated second.
.equ EW_YELLOW_AT,     160
.equ NS_GREEN_AT,      200
.equ NS_YELLOW_AT,     360
.equ CYCLE_TICKS,      400
.equ WALK_TICKS,       120
.equ EW_LAST_START,    32
.equ NS_LAST_START,    232

.text
main:
    # s0: device base. s1: cycle tick (-1 while waiting for Space).
    # s2: timer events processed. s3: pending bits in N/E/S/W order.
    # s4: address of WALK countdowns. s11: timer events posted by ISR.
    li s0, DEV
    li s1, -1
    li s2, 0
    li s3, 0
    la s4, walk_remaining
    li s5, 0                    # key read while a tick may be arriving
    li s6, 8                    # MIE mask, also used by the handler
    li s11, 0

    sw zero, TIMER_CONTROL(s0)
    la t0, timer_interrupt
    csrw 0x305, t0              # mtvec
    li t0, IRQ_PERIOD
    sw t0, TIMER_COMPARE(s0)
    csrs 0x300, s6              # mstatus.MIE
    li t0, 0x05
    sw t0, LED(s0)
    mv a0, t0
    call render_screen

wait_for_start:
    lw t0, KEY_QUEUE(s0)
    li t1, 32                   # ASCII Space
    bne t0, t1, wait_for_start
    li s1, 0
    li t0, 3                    # enable timer and its interrupt
    sw t0, TIMER_CONTROL(s0)
    call update_outputs

main_loop:
    # Always process elapsed ticks before checking the next key.
    beq s2, s11, poll_key
    addi s2, s2, 1
    call advance_tick
    call update_outputs
    j main_loop

poll_key:
    bnez s5, dispatch_key
    lw s5, KEY_QUEUE(s0)
    beqz s5, main_loop
    bne s2, s11, main_loop     # apply a coincident timer tick first
dispatch_key:
    mv t0, s5
    li s5, 0
    ori t0, t0, 32              # accept uppercase and lowercase letters
    li t1, 110                  # n
    li t2, 0
    beq t0, t1, request_walk
    li t1, 101                  # e
    li t2, 1
    beq t0, t1, request_walk
    li t1, 115                  # s
    li t2, 2
    beq t0, t1, request_walk
    li t1, 119                  # w
    li t2, 3
    bne t0, t1, main_loop       # includes Space while running

request_walk:
    slli t0, t2, 2
    add t0, s4, t0
    lw t1, 0(t0)
    bnez t1, main_loop          # ignore presses for an active walk
    li t0, 1
    sll t0, t0, t2
    or s3, s3, t0               # duplicates leave the existing bit set
    call update_outputs
    j main_loop

advance_tick:
    addi s1, s1, 1
    li t0, CYCLE_TICKS
    blt s1, t0, age_walks
    li s1, 0                    # preserve pending requests across wrap

age_walks:
    mv t0, s4
    addi t1, s4, 16
age_next:
    lw t2, 0(t0)
    beqz t2, age_done
    addi t2, t2, -1
    sw t2, 0(t0)
age_done:
    addi t0, t0, 4
    bne t0, t1, age_next
    ret

update_outputs:
    # Select vehicle LEDs and crosswalks eligible to start now.
    li t0, EW_YELLOW_AT
    blt s1, t0, ew_green
    li t0, NS_GREEN_AT
    blt s1, t0, ew_yellow
    li t0, NS_YELLOW_AT
    blt s1, t0, ns_green

    li a0, 0x09                # N/S yellow, E/W red
    li a1, 0
    j draw_walks

ew_green:
    li a0, 0x07
    li a1, 0
    li t0, EW_LAST_START
    blt t0, s1, draw_walks
    li a1, 0x05                # N and S
    j draw_walks

ew_yellow:
    li a0, 0x06
    li a1, 0
    j draw_walks

ns_green:
    li a0, 0x0d
    li a1, 0
    li t0, NS_LAST_START
    blt t0, s1, draw_walks
    li a1, 0x0a                # E and W

draw_walks:
    and a1, a1, s3              # walk requests to start
    xor s3, s3, a1              # remove only requests starting now
    mv t0, s4
    addi t1, s4, 16
    li t2, 1
walk_next:
    and t3, a1, t2
    beqz t3, walk_status
    li t3, WALK_TICKS
    sw t3, 0(t0)
walk_status:
    lw t3, 0(t0)
    beqz t3, walk_done
    slli t3, t2, 4
    or a0, a0, t3
walk_done:
    slli t2, t2, 1
    addi t0, t0, 4
    bne t0, t1, walk_next
    lw t0, LED(s0)
    beq a0, t0, outputs_done
    sw a0, LED(s0)
    j render_screen             # tail call: return to the main loop
outputs_done:
    ret

timer_interrupt:
    # s11 is reserved for this handler. s0 is initialized before enabling it.
    addi s11, s11, 1
    sw zero, TIMER_ACK(s0)
    # This MustyV core does not restore MIE on mret. Re-enable it here.
    csrs 0x300, s6
    mret

.data
walk_remaining:
    .word 0, 0, 0, 0

# render_screen(a0 = LED pattern)
# s7 is the framebuffer stride. s8 points at the centered panel.
# s9 keeps the output pattern and s10 walks the direction descriptors.
.text
render_screen:
    li t0, VGA
    lw t1, 0(t0)
    lw t2, 4(t0)
    li t3, PANEL_W
    blt t1, t3, screen_done
    li t4, PANEL_H
    blt t2, t4, screen_done

    addi sp, sp, -32
    sw ra, 28(sp)
    sw s7, 24(sp)
    sw s8, 20(sp)
    sw s9, 16(sp)
    sw s10, 12(sp)
    mv s7, t1
    mv s9, a0
    sub t3, t1, t3
    srli t3, t3, 1
    sub t4, t2, t4
    srli t4, t4, 1
    mul t4, t4, s7
    add t3, t3, t4
    li s8, FRAMEBUFFER
    add s8, s8, t3
    sw zero, 12(t0)             # clear to palette index zero

    li t0, PALETTE
    la t1, screen_palette
    li t2, 6
set_color:
    lw t3, 0(t1)
    sw t3, 0(t0)
    addi t0, t0, 4
    addi t1, t1, 4
    addi t2, t2, -1
    bnez t2, set_color

    la a0, header_text
    li a1, 0
    li a2, 2
    li a3, COLOR_TEXT
    call draw_text
    la a0, light_header
    li a1, 24
    li a2, 2
    li a3, COLOR_TEXT
    call draw_text
    la a0, walk_header
    li a1, 66
    li a2, 2
    li a3, COLOR_TEXT
    call draw_text

    la s10, direction_rows
row_next:
    lw a0, 0(s10)
    beqz a0, screen_present
    li a1, 10
    lbu a2, 4(s10)
    li a3, COLOR_TEXT
    call draw_text

    lbu t0, 5(s10)
    srl t0, s9, t0
    andi t0, t0, 3
    slli t1, t0, 2
    la a0, vehicle_words
    add a0, a0, t1
    lw a0, 0(a0)
    addi a3, t0, 1             # red, yellow, green palette indices
    li a1, 24
    lbu a2, 4(s10)
    call draw_text

    lbu t0, 6(s10)
    and t0, s9, t0
    la a0, stop_text
    li a3, COLOR_STOP
    beqz t0, draw_walk_word
    la a0, go_text
    li a3, COLOR_GREEN
draw_walk_word:
    li a1, 66
    lbu a2, 4(s10)
    call draw_text
    addi s10, s10, 8
    j row_next

screen_present:
    li t0, VGA
    sw zero, 8(t0)
    lw s10, 12(sp)
    lw s9, 16(sp)
    lw s8, 20(sp)
    lw s7, 24(sp)
    lw ra, 28(sp)
    addi sp, sp, 32
screen_done:
    ret

# draw_text(a0 = uppercase string, a1 = x, a2 = y, a3 = color)
# Each 5 x 7 glyph has single-pixel strokes and one pixel of spacing.
draw_text:
    mul t0, a2, s7
    add t0, t0, a1
    add t0, t0, s8
text_next:
    lbu t1, 0(a0)
    beqz t1, text_done
    li t2, 32
    beq t1, t2, text_advance
    addi t1, t1, -65
    slli t1, t1, 3
    la t2, screen_font
    add t1, t1, t2
    mv t2, t0
    li t3, 7
glyph_row:
    lbu t4, 0(t1)
    mv t5, t2
    li t6, 16
glyph_pixel:
    and a4, t4, t6
    beqz a4, glyph_skip
    sb a3, 0(t5)
glyph_skip:
    addi t5, t5, 1
    srli t6, t6, 1
    bnez t6, glyph_pixel
    add t2, t2, s7
    addi t1, t1, 1
    addi t3, t3, -1
    bnez t3, glyph_row
text_advance:
    addi a0, a0, 1
    addi t0, t0, 6
    j text_next
text_done:
    ret

.data
screen_palette:
    .word 0x101a2b, 0xf1f5ff, 0xff666f, 0xffce60, 0x59efa8, 0xc4cddd
vehicle_words:
    .word red_text, red_text, yellow_text, green_text
# Each row contains the label address, y coordinate, shift, and WALK mask.
direction_rows:
    .word north_text
    .byte 16, 2, 16, 0
    .word east_text
    .byte 30, 0, 32, 0
    .word south_text
    .byte 44, 2, 64, 0
    .word west_text
    .byte 58, 0, 128, 0
    .word 0
header_text: .asciz "DIR"
light_header: .asciz "LIGHT"
walk_header: .asciz "WALK"
north_text:  .asciz "N"
east_text:   .asciz "E"
south_text:  .asciz "S"
west_text:   .asciz "W"
red_text:    .asciz "RED"
yellow_text: .asciz "YELLOW"
green_text:  .asciz "GREEN"
stop_text:   .asciz "STOP"
go_text:     .asciz "GO"

screen_font:
    .byte 14, 17, 17, 31, 17, 17, 17, 0  # A
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # B
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # C
    .byte 30, 17, 17, 17, 17, 17, 30, 0  # D
    .byte 31, 16, 16, 30, 16, 16, 31, 0  # E
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # F
    .byte 14, 17, 16, 23, 17, 17, 15, 0  # G
    .byte 17, 17, 17, 31, 17, 17, 17, 0  # H
    .byte 14, 4, 4, 4, 4, 4, 14, 0  # I
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # J
    .byte 17, 18, 20, 24, 20, 18, 17, 0  # K
    .byte 16, 16, 16, 16, 16, 16, 31, 0  # L
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # M
    .byte 17, 25, 21, 19, 17, 17, 17, 0  # N
    .byte 14, 17, 17, 17, 17, 17, 14, 0  # O
    .byte 30, 17, 17, 30, 16, 16, 16, 0  # P
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # Q
    .byte 30, 17, 17, 30, 20, 18, 17, 0  # R
    .byte 15, 16, 16, 14, 1, 1, 30, 0  # S
    .byte 31, 4, 4, 4, 4, 4, 4, 0  # T
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # U
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # V
    .byte 17, 17, 17, 21, 21, 21, 10, 0  # W
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # X
    .byte 17, 17, 10, 4, 4, 4, 4, 0  # Y
    .byte 0, 0, 0, 0, 0, 0, 0, 0  # Z
