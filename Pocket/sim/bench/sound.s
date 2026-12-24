# Sound chip interrupt, or with XA=1 a disc stream with audio sectors; original code, no BIOS.
# 0x80001000 holds the number of the step that is running; 0x600D600D to 0x80001FFC: all passed.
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
	.macro spu reg, val
	ori   $8, $0, \val
	sh    $8, \reg($16)
	.endm
	.macro irqwait            # interrupt 9 and status bit 6, then acknowledge both
81:	lw    $8, 0x1070($16)
	nop
	andi  $8, $8, 0x200
	beqz  $8, 81b
	nop
82:	lhu   $8, 0x1DAE($16)
	nop
	andi  $8, $8, 0x40
	beqz  $8, 82b
	nop
	spu   0x1DAA, 0x8000
	li    $8, -0x201
	sw    $8, 0x1070($16)
83:	lhu   $8, 0x1DAE($16)
	lw    $9, 0x1070($16)
	andi  $8, $8, 0x40
	andi  $9, $9, 0x200
	or    $8, $8, $9
	bnez  $8, 83b
	nop
	.endm
	.macro irqnone            # nothing yet
84:	lw    $8, 0x1070($16)
	nop
	andi  $8, $8, 0x200
	bnez  $8, 84b
	nop
	.endm
	sw    $0, 0x1070($16)
	.ifndef XA
	step 1                    # the interrupt address reads back; no interrupt while disabled
	spu   0x1DA4, 0x0400      # byte 0x2000
1:	lhu   $8, 0x1DA4($16)
	li    $9, 0x0400
	bne   $8, $9, 1b
	nop
	spu   0x1DAA, 0x8000
	spu   0x1DA6, 0x0400
	spu   0x1DA8, 0x0000
	li    $10, 200
2:	bnez  $10, 2b
	addiu $10, $10, -1
	irqnone
	step 2                    # a transfer reaches the address
	spu   0x1DAA, 0x8040
	spu   0x1DA6, 0x03FF
	li    $10, 4              # up to 0x1FFF: not yet
3:	spu   0x1DA8, 0x0000
	li    $11, 40
4:	bnez  $11, 4b
	addiu $11, $11, -1
	addiu $10, $10, -1
	bnez  $10, 3b
	nop
	irqnone
	spu   0x1DA8, 0x0000
	irqwait
	step 3                    # a voice plays up to the address: 4 blocks of silence
	spu   0x1DA4, 0x0608
	spu   0x1C00, 0x0000
	spu   0x1C02, 0x0000
	spu   0x1C04, 0x1000
	spu   0x1C06, 0x0600
	spu   0x1C08, 0x000F
	spu   0x1C0A, 0x0000
	spu   0x1DAA, 0x8040
	spu   0x1D88, 0x0001
	li    $10, 50
5:	bnez  $10, 5b
	addiu $10, $10, -1
	irqnone
	irqwait
	step 4                    # the capture buffer position, and its half in status bit 11
	spu   0x1DA4, 0x0090      # byte 0x480: second buffer, first half
	spu   0x1DAA, 0x8040
	irqwait
6:	lhu   $8, 0x1DAE($16)
	nop
	andi  $8, $8, 0x0800
	beqz  $8, 6b
	nop
7:	lhu   $8, 0x1DAE($16)
	nop
	andi  $8, $8, 0x0800
	bnez  $8, 7b
	nop
	step 5                    # transfer mode bits: status follows control
	spu   0x1DAA, 0x8021
8:	lhu   $8, 0x1DAE($16)
	li    $9, 0x01A1
	andi  $8, $8, 0x07FF
	bne   $8, $9, 8b
	nop
	.else
	.macro cdidx n
	li    $8, \n
	sb    $8, 0x1800($16)
	.endm
	.macro cdparam v
	li    $8, \v
	sb    $8, 0x1802($16)
	.endm
	.macro cdcmd c            # parameters are written; index 0
	li    $8, \c
	sb    $8, 0x1801($16)
	cdidx 1
91:	lbu   $8, 0x1803($16)
	nop
	andi  $8, $8, 7
	beqz  $8, 91b
	li    $8, 0x5F
	sb    $8, 0x1803($16)
	cdidx 0
	.endm
	step 1
	spu   0x1DB0, 0x7FFF
	spu   0x1DB2, 0x6000
	spu   0x1DAA, 0x8001
	cdidx 0
	cdparam 0xC8              # double speed, XA audio on, filter on
	cdcmd 14
	cdparam 1                 # file 1, channel 1
	cdparam 1
	cdcmd 13
	cdparam 0x00
	cdparam 0x02
	cdparam 0x20
	cdcmd 2
	cdcmd 27
	li    $18, 3              # data sectors to take
	li    $19, 0
	step 2
9:	cdidx 1
	lbu   $8, 0x1803($16)
	li    $9, 1
	andi  $8, $8, 7
	bne   $8, $9, 9b
	li    $8, 0x1F
	sb    $8, 0x1803($16)
	cdidx 0
	sb    $0, 0x1803($16)
	li    $8, 0x80
	sb    $8, 0x1803($16)
	lbu   $10, 0x1802($16)    # first byte of the data: the sector's number
	sll   $11, $19, 8
	or    $19, $11, $10
	addiu $18, $18, -1
	bnez  $18, 9b
	nop
	.endif
	sw    $19, 0x1004($17)
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
99:	b     99b
	nop
