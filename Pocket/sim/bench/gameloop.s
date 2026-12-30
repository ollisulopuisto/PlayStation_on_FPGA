# A game-like loop for the full-chain simulation; original code, no BIOS needed.
# Every frame: clear the ordering table by DMA, build Gouraud quads into it while the
# previous frame's list is being drawn, compute over RAM, wait for the drawing, start
# the next list. Vertical blanks are counted by interrupt.
# TEX: textured quads and sound DMA. DISC=n: reads n sectors by DMA meanwhile.
# Results at 0x80001000: frames, checksum, vblanks; 0x600D600D to 0x80001FFC ends the run.
	.set noreorder
	.set noat
	.ifndef FRAMES
	.equ FRAMES, 16
	.endif
	.ifndef PRIMS
	.equ PRIMS, 48
	.endif
	.text
rom:
	# copy to RAM, 0x80010000, to run from the instruction cache
	lui   $8, 0xBFC0
	ori   $8, $8, 0x100
	lui   $9, 0x8001
	li    $10, 0xE00
1:	lw    $11, 0($8)
	addiu $8, $8, 4
	sw    $11, 0($9)
	addiu $10, $10, -4
	bnez  $10, 1b
	addiu $9, $9, 4
	# exception vector: jump to the handler at 0x80010000
	lui   $8, 0x8000
	lui   $9, 0x3C1A          # lui $26, 0x8001
	ori   $9, $9, 0x8001
	sw    $9, 0x80($8)
	lui   $9, 0x0340          # jr $26
	ori   $9, $9, 0x0008
	sw    $9, 0x84($8)
	sw    $0, 0x88($8)
	sw    $0, 0x1008($8)
	lui   $9, 0x8001
	ori   $9, $9, 0x80
	jr    $9
	nop
	.org 0x100
ram:	# 0x80010000: interrupt handler (vertical blank only)
	lui   $26, 0x8000
	lw    $27, 0x1008($26)
	nop
	addiu $27, $27, 1
	sw    $27, 0x1008($26)
	lui   $26, 0x1F80
	li    $27, -2
	sw    $27, 0x1070($26)
	mfc0  $27, $14
	nop
	jr    $27
	.word 0x42000010          # rfe
	.org 0x180
main:	# 0x80010080
	lui   $16, 0x1F80         # I/O
	lui   $17, 0x8000         # RAM
	lui   $8, 0x0FFF
	ori   $8, $8, 0xFFFF
	sw    $8, 0x10F0($16)     # all DMA channels on
	sw    $0, 0x1814($16)     # GP1 reset
	lui   $8, 0x0300
	sw    $8, 0x1814($16)     # display on
	lui   $8, 0x0400
	ori   $8, $8, 2
	sw    $8, 0x1814($16)     # DMA to GP0
	lui   $8, 0x0800
	ori   $8, $8, 1
	sw    $8, 0x1814($16)     # 320 x 240
	lui   $8, 0xE300
	sw    $8, 0x1810($16)
	lui   $8, 0xE403
	ori   $8, $8, 0xBD3F      # 319, 239
	sw    $8, 0x1810($16)
	lui   $8, 0xE500
	sw    $8, 0x1810($16)
	sw    $0, 0x1070($16)
	li    $8, 1
	sw    $8, 0x1074($16)     # vertical blank on
	lui   $8, 0x1000
	ori   $8, $8, 0x0401
	mtc0  $8, $12
	.ifdef TEX                # 4-bit texture page at x 640, palette at 640,256
	lui   $8, 0xA000
	sw    $8, 0x1810($16)
	li    $8, 640
	sw    $8, 0x1810($16)
	lui   $8, 64              # 16 x 64 pixels of VRAM = 64 x 64 texels
	ori   $8, $8, 16
	sw    $8, 0x1810($16)
	li    $9, 512
	lui   $10, 0x1234
	ori   $10, $10, 0x5678
	lui   $11, 0x0F1E
	ori   $11, $11, 0x2D3B
tex:	sw    $10, 0x1810($16)
	addiu $9, $9, -1
	bnez  $9, tex
	addu  $10, $10, $11
	lui   $8, 0xA000
	sw    $8, 0x1810($16)
	lui   $8, 256
	ori   $8, $8, 640
	sw    $8, 0x1810($16)
	lui   $8, 1
	ori   $8, $8, 16
	sw    $8, 0x1810($16)
	li    $9, 8
	lui   $10, 0x7C1F
	ori   $10, $10, 0x03E1
	lui   $11, 0x0843
	ori   $11, $11, 0x1085
pal:	sw    $10, 0x1810($16)
	addiu $9, $9, -1
	bnez  $9, pal
	addu  $10, $10, $11
	.endif
	.ifdef DISC               # read from 00:02:20 at double speed, 2048 bytes a sector
	.macro cdcmd c
	sb    $0, 0x1800($16)
	li    $8, \c
	sb    $8, 0x1801($16)
	li    $8, 1
	sb    $8, 0x1800($16)
91:	lbu   $8, 0x1803($16)
	nop
	andi  $8, $8, 7
	beqz  $8, 91b
	nop
	li    $8, 0x5F            # acknowledge, clear the parameters
	sb    $8, 0x1803($16)
	.endm
	sb    $0, 0x1800($16)
	li    $8, 0x80
	sb    $8, 0x1802($16)
	cdcmd 14
	sb    $0, 0x1800($16)
	sb    $0, 0x1802($16)
	li    $8, 0x02
	sb    $8, 0x1802($16)
	li    $8, 0x20
	sb    $8, 0x1802($16)
	cdcmd 2
	cdcmd 6
	li    $25, 0              # sectors read
	.endif
	li    $18, 0              # frame
	lui   $19, 0x1234
	ori   $19, $19, 0x5679    # generator
	li    $20, 0              # checksum
frame:
	.ifdef TEX                # sound RAM upload by DMA while the picture is drawn
	li    $8, 0x2000
	sh    $8, 0x1DA6($16)
	li    $8, 0x20
	sh    $8, 0x1DAA($16)
	lui   $8, 0x0001          # the program itself: not all zero
	sw    $8, 0x10C0($16)
	lui   $8, 0x0004
	ori   $8, $8, 0x10
	sw    $8, 0x10C4($16)
	lui   $8, 0x0100
	ori   $8, $8, 0x0201
	sw    $8, 0x10C8($16)
	.endif
	andi  $8, $18, 1          # table and packets of this frame: 0x80020000 or 0x80030000
	sll   $8, $8, 16
	lui   $21, 0x8002
	addu  $21, $21, $8
	addiu $8, $21, 0xFC       # clear 64 entries, last to first
	sw    $8, 0x10E0($16)
	li    $8, 64
	sw    $8, 0x10E4($16)
	lui   $8, 0x1100
	ori   $8, $8, 2
	sw    $8, 0x10E8($16)
	nop
	addiu $22, $21, 0x100     # packets
	li    $23, PRIMS
prim:	# x, y, colour from the generator
	srl   $9, $19, 1
	andi  $10, $19, 1
	subu  $10, $0, $10
	lui   $11, 0xA300
	and   $10, $10, $11
	xor   $19, $9, $10
	andi  $12, $19, 0xFF      # x
	srl   $13, $19, 8
	andi  $13, $13, 0x7F      # y
	sll   $13, $13, 16
	or    $24, $12, $13
	.ifdef TEX                # every other one is a textured quad
	andi  $9, $23, 1
	bnez  $9, plain
	nop
	lui   $9, 0x2C80
	ori   $9, $9, 0x8080
	sw    $9, 4($22)
	sw    $24, 8($22)
	lui   $9, 0x4028          # palette 640,256
	sw    $9, 12($22)
	addiu $8, $24, 40
	sw    $8, 16($22)
	lui   $9, 0x000A          # page x 640, 4 bits
	ori   $9, $9, 63
	sw    $9, 20($22)
	lui   $8, 40
	addu  $8, $24, $8
	sw    $8, 24($22)
	li    $9, 0x3F00
	sw    $9, 28($22)
	addiu $8, $8, 40
	sw    $8, 32($22)
	li    $9, 0x3F3F
	sw    $9, 36($22)
	b     link
	lui   $11, 0x0900
plain:
	.endif
	lui   $9, 0x3800
	srl   $10, $19, 9
	lui   $11, 0x00FF
	ori   $11, $11, 0xFFFF
	and   $10, $10, $11
	or    $9, $9, $10
	sw    $9, 4($22)
	sw    $24, 8($22)
	xor   $9, $10, $11
	sw    $9, 12($22)
	addiu $8, $24, 40
	sw    $8, 16($22)
	sw    $10, 20($22)
	lui   $8, 40
	addu  $8, $24, $8
	sw    $8, 24($22)
	sw    $9, 28($22)
	addiu $8, $8, 40
	sw    $8, 32($22)
	lui   $11, 0x0800
link:	srl   $9, $19, 20         # link into a table entry
	andi  $9, $9, 0xFC
	addu  $9, $21, $9
	lw    $10, 0($9)
	nop
	or    $10, $10, $11
	sw    $10, 0($22)
	sll   $11, $22, 8
	srl   $11, $11, 8
	sw    $11, 0($9)
	addiu $23, $23, -1
	bnez  $23, prim
	addiu $22, $22, 40
	.ifdef DISC               # a sector is ready: DMA it to 0x80050000 on, while the GPU draws
	li    $8, 1
	sb    $8, 0x1800($16)
	lbu   $8, 0x1803($16)
	li    $9, 1
	andi  $8, $8, 7
	bne   $8, $9, nodisc
	li    $9, DISC
	beq   $25, $9, nodisc
	li    $8, 0x1F
	sb    $8, 0x1803($16)
	sb    $0, 0x1800($16)
	sb    $0, 0x1803($16)
	li    $8, 0x80
	sb    $8, 0x1803($16)
	lui   $9, 0x0005
	sll   $8, $25, 11
	addu  $9, $9, $8
	sw    $9, 0x10B0($16)
	lui   $9, 1
	ori   $9, $9, 512
	sw    $9, 0x10B4($16)
	lui   $9, 0x1100
	sw    $9, 0x10B8($16)
	lui   $10, 0x0100
92:	lw    $8, 0x10B8($16)
	nop
	and   $8, $8, $10
	bnez  $8, 92b
	nop
	addiu $25, $25, 1
nodisc:
	.endif
	# game logic: read, multiply, write back over 8 KB
	lui   $8, 0x8004
	li    $9, 2048
	li    $11, 0x6D
logic:	lw    $10, 0($8)
	multu $10, $11
	mflo  $10
	addu  $10, $10, $19
	addu  $20, $20, $10
	sw    $10, 0($8)
	addiu $9, $9, -1
	bnez  $9, logic
	addiu $8, $8, 4
	# wait for the previous list, then start this one
sync:	lw    $8, 0x10A8($16)
	lui   $9, 0x0100
	and   $8, $8, $9
	bnez  $8, sync
	nop
sync2:	lw    $8, 0x1814($16)
	lui   $9, 0x0400
	and   $8, $8, $9
	beqz  $8, sync2
	nop
	lui   $8, 0x0500          # show what was drawn (the core flips its two view buffers)
	sw    $8, 0x1814($16)
	addiu $8, $21, 0xFC
	sll   $8, $8, 8
	srl   $8, $8, 8
	sw    $8, 0x10A0($16)
	sw    $0, 0x10A4($16)
	lui   $8, 0x0100
	ori   $8, $8, 0x0401
	sw    $8, 0x10A8($16)
	addiu $18, $18, 1
	.ifdef DISC               # until all sectors are in
	li    $8, DISC
	bne   $25, $8, frame
	nop
	.else
	li    $8, FRAMES
	bne   $18, $8, frame
	nop
	.endif
last:	lw    $8, 0x10A8($16)
	lui   $9, 0x0100
	and   $8, $8, $9
	bnez  $8, last
	nop
last2:	lw    $8, 0x1814($16)
	lui   $9, 0x0400
	and   $8, $8, $9
	beqz  $8, last2
	nop
	lui   $8, 0x0500          # show the last picture
	sw    $8, 0x1814($16)
	.ifdef DISC               # the drive tells where it is (GetlocP): track 1, 00:02 absolute, 00:00 in the track
94:	sb    $0, 0x1800($16)
	li    $8, 17
	sb    $8, 0x1801($16)
	li    $8, 1
	sb    $8, 0x1800($16)
95:	lbu   $8, 0x1803($16)
	nop
	andi  $8, $8, 7
	beqz  $8, 95b
	li    $9, 0x5F
	li    $10, 3
	bne   $8, $10, 97f        # a sector came first: try again
	li    $11, 0
	li    $12, 8
96:	lbu   $10, 0x1801($16)    # sum of digits of: 01 01 00 00 ff 00 02 ff, without the frames
	li    $13, 4
	beq   $12, $13, 98f
	li    $13, 1
	beq   $12, $13, 98f
	nop
	sll   $11, $11, 2
	addu  $11, $11, $10
98:	addiu $12, $12, -1
	bnez  $12, 96b
	nop
	sb    $9, 0x1803($16)
	li    $13, 0x502          # ((((1*4+1)*4+0)*4+0)*4+0)*4+2
	beq   $11, $13, 99f
	nop
97:	sb    $9, 0x1803($16)
	b     94b
	nop
99:
	.endif
	.ifdef DISC               # word 3 (0x100C): checksum of the sectors, h = 3 h + word
	lui   $8, 0x8005
	li    $9, DISC * 512
	li    $11, 0
93:	lw    $10, 0($8)
	sll   $12, $11, 1
	addu  $11, $11, $12
	addu  $11, $11, $10
	addiu $9, $9, -1
	bnez  $9, 93b
	addiu $8, $8, 4
	sw    $11, 0x100C($17)
	.endif
	sw    $18, 0x1000($17)
	sw    $20, 0x1004($17)    # word 2 (0x1008) is the count of vertical blanks
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
stop:	b     stop
	nop
	.org 0xF00
