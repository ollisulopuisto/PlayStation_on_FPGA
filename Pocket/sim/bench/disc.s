# CD audio tracks, or with STREAM=n: n data sectors at double speed while the program counts.
# Original code, no BIOS. 0x80001000 holds the number of the step that is running;
# 0x600D600D to 0x80001FFC: all passed.
	.set noreorder
	.set noat
	.text
rom:	lui   $8, 0xBFC0          # copy to RAM, 0x80010000, to run from the instruction cache
	lui   $9, 0x8001
	li    $10, 0x1000
1:	lw    $11, 0($8)
	addiu $8, $8, 4
	sw    $11, 0($9)
	addiu $10, $10, -4
	bnez  $10, 1b
	addiu $9, $9, 4
	lui   $9, 0x8001
	ori   $9, $9, 0x40
	jr    $9
	nop
	.org 0x40
	lui   $16, 0x1F80
	lui   $17, 0x8000
	.macro step n
	li    $8, \n
	sw    $8, 0x1000($17)
	.endm
	.macro cdidx n
	li    $8, \n
	sb    $8, 0x1800($16)
	.endm
	.macro cdparam v
	li    $8, \v
	sb    $8, 0x1802($16)
	.endm
	.macro cdint n            # waits for interrupt \n and leaves the index at 1
	cdidx 1
91:	lbu   $8, 0x1803($16)
	li    $9, \n
	andi  $8, $8, 7
	bne   $8, $9, 91b
	nop
	.endm
	.macro cdack
	cdidx 1
	li    $8, 0x1F
	sb    $8, 0x1803($16)
	.endm
	.macro cdcmd c            # sends the command; the parameters are written
	cdidx 0
	li    $8, \c
	sb    $8, 0x1801($16)
	.endm
	.macro cdwant v           # stops here unless the next byte of the answer is \v
	lbu   $8, 0x1801($16)
	li    $9, \v
92:	bne   $8, $9, 92b
	nop
	.endm
	li    $8, 0x08888888      # all DMA channels on
	sw    $8, 0x10F0($16)
	sw    $0, 0x1070($16)
	cdidx 0
	.ifndef STREAM
	li    $8, 0x7FFF          # CD volume, sound chip on, CD audio on
	sh    $8, 0x1DB0($16)
	li    $8, 0x6000
	sh    $8, 0x1DB2($16)
	li    $8, 0xC001
	sh    $8, 0x1DAA($16)
	step 1                    # GetTN: tracks 1 to 3
	cdcmd 19
	cdint 3
	lbu   $8, 0x1801($16)     # status
	cdwant 0x01
	cdwant 0x03
	cdack
	step 2                    # GetTD: the lead-out, track 2, and a track that is not there
	cdidx 0
	cdparam 0
	cdcmd 20
	cdint 3
	lbu   $8, 0x1801($16)
	cdwant 0x00
	cdwant LEADOUT_S
	cdack
	cdidx 0
	cdparam 0x03
	cdcmd 20
	cdint 3
	lbu   $8, 0x1801($16)
	cdwant 0x00
	cdwant 0x02
	cdack
	cdidx 0
	cdparam 0x04
	cdcmd 20
	cdint 5
	lbu   $8, 0x1801($16)
	cdwant 0x10
	cdack
	step 3                    # Play track 2 with reports and autopause
	cdidx 0
	cdparam 0x07
	cdcmd 14
	cdint 3
	cdack
	cdidx 0
	cdparam 0x02
	cdcmd 3
	cdint 3
	cdack
	cdint 1                   # 00:02:10 is reported as the track's time, 00:00:01
	lbu   $8, 0x1801($16)
	nop
	andi  $8, $8, 0x80        # it plays
93:	beqz  $8, 93b
	nop
	cdwant 0x02
	cdwant 0x01
	cdwant 0x00
	cdwant 0x80
	cdwant 0x01
	cdwant 0x00
	cdwant 0x00
	cdack
	cdint 4                   # the end of the track
	lbu   $8, 0x1801($16)
	nop
	andi  $8, $8, 0x80
94:	bnez  $8, 94b
	nop
	cdack
	step 4                    # from the last sector of track 2 through track 3 to the lead-out
	cdidx 0
	cdparam 0x01
	cdcmd 14
	cdint 3
	cdack
	cdidx 0
	cdparam 0x00
	cdparam 0x02
	cdparam 0x11
	cdcmd 2
	cdint 3
	cdack
	cdcmd 3
	cdint 3
	cdack
	cdint 4
	cdack
	step 5                    # GetlocP: track 3, its last sector
	cdcmd 17
	cdint 3
	cdwant 0x03
	cdwant 0x01
	cdwant 0x00
	cdwant 0x00
	cdwant 0x02
	cdwant 0x00
	cdwant 0x02
	cdwant 0x14
	cdack
	.else
	cdparam 0x80              # double speed
	cdcmd 14
	cdint 3
	cdack
	cdidx 0
	cdparam 0x00
	cdparam 0x02
	cdparam 0x20
	cdcmd 2
	cdint 3
	cdack
	cdcmd 6
	cdint 3
	cdack
	li    $18, 0              # work done
	li    $19, 0              # checksum
	li    $20, STREAM
	li    $21, 0x00050000
	cdidx 1
95:	lbu   $8, 0x1803($16)     # the game loop: some work, and a look at the disc
	addiu $18, $18, 1
	andi  $8, $8, 7
	beqz  $8, 95b
	nop
	cdack
	cdidx 0
	sb    $0, 0x1803($16)
	li    $8, 0x80
	sb    $8, 0x1803($16)
	sw    $21, 0x10B0($16)
	li    $8, 0x00010200
	sw    $8, 0x10B4($16)
	li    $8, 0x11000000
	sw    $8, 0x10B8($16)
96:	lw    $8, 0x10B8($16)
	li    $9, 0x01000000
	and   $8, $8, $9
	bnez  $8, 96b
	nop
	li    $9, 0x80000000
	or    $10, $9, $21
	li    $11, 512
97:	lw    $8, 0($10)
	sll   $9, $19, 1
	addu  $19, $19, $9
	addu  $19, $19, $8
	addiu $11, $11, -1
	bnez  $11, 97b
	addiu $10, $10, 4
	addiu $20, $20, -1
	li    $8, 1
	bnez  $20, 95b
	sb    $8, 0x1800($16)
	.endif
	sw    $18, 0x1004($17)
	sw    $19, 0x1008($17)
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
99:	b     99b
	nop
