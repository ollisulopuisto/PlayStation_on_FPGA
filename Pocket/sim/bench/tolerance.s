# Things a game may do that stopped or hung the core; original code, no BIOS needed.
# 0x80001000 holds the number of the step that is running; 0x600D600D to 0x80001FFC: all passed.
# The bench prints where it stopped (HALT, or the end of the cycle budget without a RESULT).
	.set noreorder
	.set noat
	.text
	lui   $16, 0x1F80
	lui   $17, 0x8000
	.macro step n
	li    $8, \n
	sw    $8, 0x1000($17)
	.endm
	step 1                    # unknown I/O addresses
	lw    $9, 0x1000($16)
	lw    $9, 0x1018($16)
	lhu   $9, 0x1048($16)
	lw    $9, 0x1130($16)
	sw    $0, 0x1130($16)
	sw    $0, 0x1064($16)
	step 2                    # GP1 commands without a meaning
	lui   $9, 0x1000
	ori   $9, $9, 9
	sw    $9, 0x1814($16)
	lui   $9, 0x0900
	sw    $9, 0x1814($16)
	step 3                    # a polyline of 20 points
	lui   $9, 0x4880
	sw    $9, 0x1810($16)
	li    $10, 20
1:	sw    $10, 0x1810($16)
	addiu $10, $10, -1
	bnez  $10, 1b
	nop
	lui   $9, 0x5000
	ori   $9, $9, 0x5000
	sw    $9, 0x1810($16)
	step 4                    # after it the GPU takes commands: E3, read back
	lui   $9, 0xE300
	ori   $9, $9, 0x0C55
	sw    $9, 0x1810($16)
	lui   $9, 0x1000
	ori   $9, $9, 3
	sw    $9, 0x1814($16)
	lw    $10, 0x1810($16)
	li    $11, 0x0C55
2:	bne   $10, $11, 2b
	nop
	step 5                    # transfer to VRAM by a mirror of 0xA0; a pixel pair that looks like a command
	lui   $9, 0xA100
	sw    $9, 0x1810($16)
	lui   $9, 0x0010
	sw    $9, 0x1810($16)
	lui   $9, 1
	ori   $9, $9, 2
	sw    $9, 0x1810($16)
	lui   $9, 0xE300
	ori   $9, $9, 0x0111
	sw    $9, 0x1810($16)
	lui   $9, 0x1000
	ori   $9, $9, 3
	sw    $9, 0x1814($16)
	lw    $10, 0x1810($16)
	nop
3:	bne   $10, $11, 3b
	nop
	step 6                    # timer 2 reaches its target: flag 11
	li    $9, 200
	sw    $9, 0x1128($16)
	li    $9, 8
	sw    $9, 0x1124($16)
4:	lw    $10, 0x1124($16)
	nop
	andi  $10, $10, 0x0800
	beqz  $10, 4b
	nop
	step 7                    # DMA from sound RAM ends
	lui   $9, 0x0FFF
	ori   $9, $9, 0xFFFF
	sw    $9, 0x10F0($16)
	lui   $9, 5
	sw    $9, 0x10C0($16)
	lui   $9, 1
	ori   $9, $9, 16
	sw    $9, 0x10C4($16)
	lui   $9, 0x0100
	ori   $9, $9, 0x0200
	sw    $9, 0x10C8($16)
	lui   $11, 0x0100
5:	lw    $10, 0x10C8($16)
	nop
	and   $10, $10, $11
	bnez  $10, 5b
	nop
	step 8                    # an unknown disc command answers INT5
	sb    $0, 0x1800($16)
	li    $9, 0x40
	sb    $9, 0x1801($16)
	li    $9, 1
	sb    $9, 0x1800($16)
6:	lbu   $10, 0x1803($16)
	nop
	andi  $10, $10, 7
	li    $11, 5
	bne   $10, $11, 6b
	nop
	step 9                    # a drawing list that waits for the CPU to add its end
	li    $9, 0x2000
	sw    $9, 0x2000($17)
	sw    $9, 0x10A0($16)
	sw    $0, 0x10A4($16)
	lui   $9, 0x0100
	ori   $9, $9, 0x0401
	sw    $9, 0x10A8($16)
	li    $10, 50
7:	bnez  $10, 7b
	addiu $10, $10, -1
	lui   $9, 0x00FF
	ori   $9, $9, 0xFFFF
	sw    $9, 0x2000($17)
	lui   $11, 0x0100
8:	lw    $10, 0x10A8($16)
	nop
	and   $10, $10, $11
	bnez  $10, 8b
	nop
	step 10                   # GTE: CDP, DCPL, and functions and moves without a meaning
	lui   $9, 0x4000          # coprocessor 2 on, exceptions go to RAM
	mtc0  $9, $12
	nop
	nop
	.word 0x4A280414          # CDP
	.word 0x4A680029          # DCPL
	.word 0x4A00001A
	.word 0x4A00003B
	mfc2  $10, $22
	nop
	.word 0x49000000
	nop
	step 11                   # instructions without a meaning raise an exception: reserved, or coprocessor
	bal   10f
	nop
	mfc0  $26, $13            # the handler: cause to $26, return behind the instruction
	mfc0  $27, $14
	nop
	addiu $27, $27, 4
	jr    $27
	.word 0x42000010          # rfe
10:	li    $10, 6
	move  $11, $17
11:	lw    $9, 0($31)
	addiu $31, $31, 4
	sw    $9, 0x80($11)
	addiu $10, $10, -1
	bnez  $10, 11b
	addiu $11, $11, 4
	.macro trap word, code
	li    $26, 0
	.word \word
	nop
	nop
	andi  $26, $26, 0x7C
	li    $10, \code
12:	bne   $26, $10, 12b
	nop
	.endm
	trap  0x0000000C, 0x20    # syscall, as a control
	trap  0x00000001, 0x28
	trap  0x0000003F, 0x28
	trap  0x60000000, 0x28
	trap  0xFC000000, 0x28
	trap  0x44000000, 0x2C
	trap  0x4C000000, 0x2C
	step 12                   # timer 2 counts on past its target and interrupts there
	li    $9, 0xF000
	sw    $9, 0x1128($16)
	li    $9, 0x0050          # no reset at the target, interrupt at the target, every time
	sw    $9, 0x1124($16)
	li    $9, 300
	sw    $9, 0x1128($16)
	sw    $0, 0x1070($16)
13:	lw    $10, 0x1070($16)
	nop
	andi  $10, $10, 0x40
	beqz  $10, 13b
	nop
	lw    $10, 0x1120($16)
	nop
	sltiu $10, $10, 300
14:	bnez  $10, 14b
	nop
	li    $9, 0xFF00          # nothing at the overflow: that was not asked for
	sw    $9, 0x1120($16)
	sw    $0, 0x1070($16)
22:	lw    $10, 0x1120($16)
	nop
	sltiu $10, $10, 200
	beqz  $10, 22b
	lw    $10, 0x1070($16)
	nop
	andi  $10, $10, 0x40
23:	bnez  $10, 23b
	nop
	step 13                   # DMA without the master interrupt enable: flag, no interrupt
	sw    $0, 0x1070($16)
	lui   $9, 0x7F40          # clear all flags; channel 6 on, master off
	sw    $9, 0x10F4($16)
	.macro otc
	li    $9, 0x2100
	sw    $9, 0x10E0($16)
	li    $9, 16
	sw    $9, 0x10E4($16)
	lui   $9, 0x1100
	ori   $9, $9, 2
	sw    $9, 0x10E8($16)
	lui   $11, 0x0100
15:	lw    $10, 0x10E8($16)
	nop
	and   $10, $10, $11
	bnez  $10, 15b
	nop
	.endm
	otc
	lw    $10, 0x10F4($16)
	lui   $11, 0x4040
16:	bne   $10, $11, 16b
	lw    $10, 0x1070($16)
	nop
	andi  $10, $10, 8
17:	bnez  $10, 17b
	nop
	step 14                   # with it: interrupt, and the summary bit 31 until the flag is cleared
	lui   $9, 0x7FC0
	sw    $9, 0x10F4($16)
	otc
	lw    $10, 0x10F4($16)
	lui   $11, 0xC0C0
18:	bne   $10, $11, 18b
	lw    $10, 0x1070($16)
	nop
	andi  $10, $10, 8
19:	beqz  $10, 19b
	nop
	lui   $9, 0x40C0
	sw    $9, 0x10F4($16)
	lw    $10, 0x10F4($16)
	lui   $11, 0x00C0
20:	bne   $10, $11, 20b
	nop
	step 15                   # MDEC after a reset: output empty, nothing to do
	lui   $9, 0x8000
	sw    $9, 0x1824($16)
	lw    $10, 0x1824($16)
	lui   $11, 0x8004
21:	bne   $10, $11, 21b
	nop
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
9:	b     9b
	nop
