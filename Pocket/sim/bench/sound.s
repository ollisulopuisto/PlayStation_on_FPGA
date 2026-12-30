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
	.macro sdma ram, addr, bcr, dir   # sound DMA, \dir: 1 to sound RAM, 0 from it
	spu   0x1DAA, 0x8001
	spu   0x1DA6, \addr / 8
	spu   0x1DAA, 0x8031 - 0x10 * \dir
	li    $8, \ram
	sw    $8, 0x10C0($16)
	li    $8, \bcr
	sw    $8, 0x10C4($16)
	li    $8, 0x01000200 + \dir
	sw    $8, 0x10C8($16)
85:	lw    $8, 0x10C8($16)
	li    $9, 0x01000000
	and   $8, $8, $9
	bnez  $8, 85b
	nop
	.endm
	.macro capwait want       # until status bit 11 is \want
86:	lhu   $8, 0x1DAE($16)
	nop
	andi  $8, $8, 0x0800
	xori  $8, $8, 0x0800 * \want
	bnez  $8, 86b
	nop
	.endm
	.macro same ram, val, words   # stops here unless all words are \val
	li    $10, \ram
	li    $11, \words
	li    $9, \val
87:	lw    $8, 0($10)
	addiu $11, $11, -1
88:	bne   $8, $9, 88b
	nop
	bnez  $11, 87b
	addiu $10, $10, 4
	.endm
	li    $8, 0x08888888      # all DMA channels on
	sw    $8, 0x10F0($16)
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
	step 6                    # sound RAM reads back by DMA; the old data is in the data cache
	li    $10, 0x80002000
	li    $11, 64
	li    $12, 0x12345678
1:	sw    $12, 0($10)
	sw    $0, 0x1000($10)
	lw    $8, 0x1000($10)
	sll   $8, $12, 1
	srl   $12, $12, 31
	xor   $12, $12, $8
	addiu $11, $11, -1
	xori  $12, $12, 0x0F31
	bnez  $11, 1b
	addiu $10, $10, 4
	sdma  0x2000, 0x3000, 0x00040010, 1
	sdma  0x3000, 0x3000, 0x00040010, 0
	li    $10, 0x80002000
	li    $11, 64
2:	lw    $8, 0($10)
	lw    $9, 0x1000($10)
	addiu $11, $11, -1
3:	bne   $8, $9, 3b
	nop
	bnez  $11, 2b
	addiu $10, $10, 4
	step 7                    # voices 1 and 3 and the silent disc fill their capture buffers
	sdma  0x2000, 0x0000, 0x00040010, 1
	sdma  0x2000, 0x0400, 0x00040010, 1
	sdma  0x2000, 0x0C00, 0x00040010, 1
	li    $8, 0x77770700      # one looped block, all samples 0x7000
	sw    $8, 0x2000($17)
	li    $8, 0x77777777
	sw    $8, 0x2004($17)
	sw    $8, 0x2008($17)
	sw    $8, 0x200C($17)
	sdma  0x2000, 0x3800, 0x00010004, 1
	spu   0x1C10, 0x1234      # the volume must not matter
	spu   0x1C12, 0x0000
	spu   0x1C14, 0x1000
	spu   0x1C16, 0x0700
	spu   0x1C18, 0x00FF
	spu   0x1C1A, 0x0000
	spu   0x1D88, 0x0002
	capwait 1
	capwait 0
	capwait 1
	capwait 0
	capwait 1
	sdma  0x4000, 0x0000, 0x00200010, 0   # all four buffers up to the middle of the last one
	sdma  0x4800, 0x0800, 0x00200010, 0
	same  0x80004000, 0, 512
	same  0x80004800, 0x6FE46FE4, 256
	same  0x80004C00, 0, 256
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
	step 3                    # the half of the disc's capture buffers that is not being written
	capwait 0
	capwait 1
	sdma  0x5000, 0x0000, 0x00080010, 0
	sdma  0x5200, 0x0400, 0x00080010, 0
	.endif
	sw    $19, 0x1004($17)
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
99:	b     99b
	nop
