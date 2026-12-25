# How long the controller takes to answer a byte, in clocks of root counter 2: 1088 for the byte at the
# usual rate, then the acknowledge. Controller libraries give up by such a counter. Original code, no BIOS.
# 0x80001004: while the CPU reads I/O registers, 0x80001008: while it runs from its cache.
	.set noreorder
	.text
rom:	lui   $8, 0xBFC0          # copy to RAM, 0x80010000, to run from the instruction cache
	lui   $9, 0x8001
	li    $10, 0x400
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
	sw    $0, 0x1074($16)
	.macro ask spin, result
	sh    $0, 0x104A($16)     # port off, then: send, select port 1, interrupt at the acknowledge
	li    $8, 0x0D
	sh    $8, 0x1048($16)
	li    $8, 0x88
	sh    $8, 0x104E($16)
	li    $8, 0x1003
	sh    $8, 0x104A($16)
	sw    $0, 0x1070($16)
	li    $8, 1
	sw    $0, 0x1124($16)     # counter 2 from 0 by the CPU clock
	sb    $8, 0x1040($16)
91:	li    $9, \spin
92:	bnez  $9, 92b
	addiu $9, $9, -1
	lw    $8, 0x1070($16)
	nop
	andi  $8, $8, 0x80
	beqz  $8, 91b
	nop
	lw    $8, 0x1120($16)
	nop
	sw    $8, \result($17)
	.endm
	ask   0, 0x1004
	ask   40, 0x1008
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
9:	b     9b
	nop
