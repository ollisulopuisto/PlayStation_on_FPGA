# Disc commands as games mix them: a status command while another one is still at work, a new place while
# reading, Pause right behind a start, sectors read twice. Original code, no BIOS.
# 0x80001000 holds the number of the step that is running; 0x600D600D to 0x80001FFC: all passed.
# The disc: sectors 20 to 39 are XA audio of file 1, channel 1; the others are data.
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
	.macro param v
	li    $8, \v
	sb    $8, 0x1802($16)
	.endm
	.macro cmd c              # the parameters are written; index 0 before and after
	li    $8, \c
	sb    $8, 0x1801($16)
	.endm
	.macro int n              # waits for an interrupt, which must be \n; $18: first byte of the answer
	bal   wait
	li    $9, \n
	.endm
	.macro same r, v          # stops here unless \r is \v
	li    $9, \v
93:	bne   \r, $9, 93b
	nop
	.endm
	.macro setloc f           # 00:02:\f
	param 0x00
	param 0x02
	param \f
	cmd   2
	int   3
	.endm
	.macro setmode m
	param \m
	cmd   14
	int   3
	.endm
	.macro quiet n            # no interrupt for about \n * 1024 clocks
	li    $4, \n
	bal   silence
	nop
	.endm
	li    $8, 0x08888888      # all DMA channels on
	sw    $8, 0x10F0($16)
	sw    $0, 0x1070($16)
	sb    $0, 0x1800($16)

	step 1                    # SeekL ends while the status is asked again and again
	setmode 0x80
	setloc 0x40
	cmd   0x15
	int   3
	bal   poll
	li    $5, 2
	cmd   1
	int   3
	same  $18, 0x02
	step 2                    # ReadN with the same polling: the sector is reported
	setloc 0x41
	cmd   6
	int   3
	bal   poll
	li    $5, 1
	step 3                    # Pause, and a status command before its second answer
	cmd   9
	int   3
	cmd   1
	bal   both
	nop
	cmd   1
	int   3
	same  $18, 0x02
	quiet 400
	step 4                    # the parameters of the next command, written while that answer comes
	setloc 0x40
	cmd   6
	int   3
	int   1
	cmd   9
	int   3
	param 5
	int   2
	param 7
	cmd   13
	int   3
	cmd   15
	int   3
	same  $19, 0x80           # mode, -, file, channel
	same  $20, 0x05
	same  $21, 0x07
	step 5                    # Pause during a seek: one second answer, not two
	setloc 0x50
	cmd   0x15
	int   3
	cmd   9
	int   3
	int   2
	quiet 400
	step 6                    # ReadN during a seek: the first sector, no answer to the seek
	setloc 0x45
	cmd   0x15
	int   3
	cmd   6
	int   3
	int   1
	cmd   16                  # GetlocL: minute, second, sector
	int   3
	same  $20, 0x45
	step 7                    # a new place while reading, twice in a row
	setloc 0x50
	cmd   27
	int   3
	setloc 0x55
	cmd   27
	int   3
	int   1
	cmd   16
	int   3
	same  $20, 0x55
	cmd   9
	int   3
	int   2
	quiet 400
	step 8                    # Pause right behind ReadS: nothing comes after it
	setloc 0x40
	cmd   27
	int   3
	cmd   9
	int   3
	int   2
	same  $18, 0x02
	quiet 1200
	step 9                    # XA audio: no data interrupt, but the drive reports that it reads
	param 1
	param 1
	cmd   13
	int   3
	setmode 0xC8
	setloc 0x20
	cmd   27
	int   3
94:	cmd   1                   # until the first sector it seeks; an interrupt 1 stops the test
	int   3
	li    $9, 0x22
	bne   $18, $9, 94b
	nop
	quiet 600                 # more sectors
	cmd   1
	int   3
	same  $18, 0x22
	cmd   16
	int   3
	same  $22, 0x01           # file
	cmd   9
	int   3
	int   2
	step 10                   # whole sectors: the head, asked for twice, then the rest
	setmode 0xA0
	setloc 0x42
	cmd   6
	int   3
	int   1
	cmd   9
	int   3
	int   2
	bal   header
	nop
	bal   header
	nop
	lui   $8, 0x8003          # the 2,048 data bytes behind it
	li    $9, 512
	bal   dma
	nop
	lw    $8, 0($8)
	lui   $9, 0x8003
	lw    $8, 0($9)
	nop
	andi  $8, $8, 0xFF
	same  $8, 42
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
stop:	b     stop
	nop

# waits for an interrupt: its number must be $9. Answer bytes 0 to 5 in $18 to $23; acknowledges
wait:	li    $8, 1
	sb    $8, 0x1800($16)
1:	lbu   $8, 0x1803($16)
	nop
	andi  $8, $8, 7
	beqz  $8, 1b
	nop
2:	bne   $8, $9, 2b
	nop
answer:	lbu   $18, 0x1801($16)
	lbu   $19, 0x1801($16)
	lbu   $20, 0x1801($16)
	lbu   $21, 0x1801($16)
	lbu   $22, 0x1801($16)
	lbu   $23, 0x1801($16)
	li    $8, 7
	sb    $8, 0x1803($16)
	jr    $31
	sb    $0, 0x1800($16)

# sends GetStat again and again until interrupt $5 comes
poll:	move  $6, $31
1:	cmd   1
	li    $8, 1
	sb    $8, 0x1800($16)
2:	lbu   $8, 0x1803($16)
	nop
	andi  $7, $8, 7
	beqz  $7, 2b
	nop
	bal   answer
	nop
	li    $8, 3
	beq   $7, $8, 1b
	nop
	bne   $7, $5, 1b
	nop
	int   3                   # of the last GetStat
	jr    $6
	nop

# waits for one interrupt 2 and one interrupt 3, in either order
both:	move  $6, $31
	li    $7, 0
	li    $5, 2
	li    $8, 1
	sb    $8, 0x1800($16)
1:	lbu   $8, 0x1803($16)
	nop
	andi  $8, $8, 7
	beqz  $8, 1b
	nop
	addu  $7, $7, $8
	bal   answer
	nop
	li    $8, 1
	sb    $8, 0x1800($16)
	addiu $5, $5, -1
	bnez  $5, 1b
	nop
	li    $8, 5
2:	bne   $7, $8, 2b
	nop
	jr    $6
	sb    $0, 0x1800($16)

silence: li   $8, 1
	sb    $8, 0x1800($16)
1:	li    $5, 50
2:	lbu   $8, 0x1803($16)
	nop
	andi  $8, $8, 7
3:	bnez  $8, 3b
	addiu $5, $5, -1
	bnez  $5, 2b
	nop
	addiu $4, $4, -1
	bnez  $4, 1b
	nop
	jr    $31
	sb    $0, 0x1800($16)

# asks for the sector and reads its head: 00:02:42, mode 2
header:	move  $6, $31
	sb    $0, 0x1803($16)
	li    $8, 0x80
	sb    $8, 0x1803($16)
	lui   $8, 0x8002
	li    $9, 3
	bal   dma
	nop
	lui   $8, 0x8002
	lw    $8, 0($8)
	lui   $9, 0x0242
	ori   $9, $9, 0x0200
1:	bne   $8, $9, 1b
	nop
	jr    $6
	nop

# disc DMA: $9 words to $8
dma:	sw    $8, 0x10B0($16)
	lui   $10, 1
	or    $10, $10, $9
	sw    $10, 0x10B4($16)
	lui   $10, 0x1100
	sw    $10, 0x10B8($16)
1:	lw    $10, 0x10B8($16)
	lui   $11, 0x0100
	and   $10, $10, $11
	bnez  $10, 1b
	nop
	jr    $31
	nop
	.org 0x1000
