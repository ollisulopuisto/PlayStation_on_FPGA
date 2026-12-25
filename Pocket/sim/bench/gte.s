# The CPU and the 3D unit together, from the instruction cache: the commands of a triangle and of a lit
# polygon, packed as in games, with moves right behind commands and commands in branch delay slots.
# Every result must equal that of the same commands with long pauses between them, first without and
# then with timer interrupts. Result words: clocks of 32 packed rounds, interrupts taken, checksum.
	.set noreorder
	.set noat
	.text
	.equ  ROUNDS, 32
	.equ  WORDS, 45              # results of a round
	lui   $16, 0x1F80
	lui   $17, 0x8000
	bal   1f
	nop
1:	addiu $8, $31, main - 1b
	lui   $9, 0x8001
	addiu $10, $0, end - main
2:	lw    $11, 0($8)
	addiu $8, $8, 4
	sw    $11, 0($9)
	addiu $10, $10, -4
	bnez  $10, 2b
	addiu $9, $9, 4
	lui   $9, 0x8001
	jr    $9
	nop

main:	lui   $20, 0x8001            # the exception handler
	addiu $8, $20, handler - main
	addiu $10, $0, table - handler
1:	lw    $11, 0($8)
	addiu $8, $8, 4
	sw    $11, 0x80($17)
	addiu $17, $17, 4
	addiu $10, $10, -4
	bnez  $10, 1b
	nop
	lui   $17, 0x8000
	sw    $0, 0x1F00($17)        # interrupts taken
	sw    $0, 0x1074($16)
	lui   $9, 0x4000             # coprocessor 2 on, exceptions go to RAM
	mtc0  $9, $12
	nop
	nop
	addiu $8, $20, table - main
	.irp  r, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30
	lw    $9, \r * 4($8)
	nop
	.word 0x48C90000 + \r * 0x800 # ctc2 $9, $r
	.endr
	lui   $21, 0x8002            # vertices and colours: 8 words a round
	move  $8, $21
	li    $10, ROUNDS * 8
	lui   $9, 0x1234
	lui   $12, 0x41C6
	ori   $12, $12, 0x4E6D
	lui   $13, 0x0FFF
	ori   $13, $13, 0x0FFF
2:	multu $9, $12
	mflo  $9
	addiu $9, $9, 12345
	srl   $11, $9, 3
	and   $11, $11, $13
	sw    $11, 0($8)
	addiu $10, $10, -1
	bnez  $10, 2b
	addiu $8, $8, 4

	.macro gap wait
	.if   \wait
	bal   pause
	nop
	.endif
	.endm
	.macro cmd wait, word
	.word \word
	gap   \wait
	.endm
	.macro out wait, reg, place
	swc2  $\reg, \place * 4($19)
	gap   \wait
	.endm
	# a round: input at $18, results at $19
	.macro round wait
	lwc2  $0, 0($18)
	lwc2  $1, 4($18)
	lwc2  $2, 8($18)
	lwc2  $3, 12($18)
	lwc2  $4, 16($18)
	lwc2  $5, 20($18)
	lwc2  $6, 24($18)
	nop
	nop
	gap   \wait
	cmd   \wait, 0x4A280030      # RTPT
	cmd   \wait, 0x4B400006      # NCLIP
	mfc2  $9, $24
	gap   \wait
	.word 0x484AF800             # cfc2 $10, $31
	gap   \wait
	sw    $9, 0($19)
	sw    $10, 4($19)
	cmd   \wait, 0x4B58002D      # AVSZ3
	out   \wait, 7, 2
	out   \wait, 12, 3
	out   \wait, 13, 4
	out   \wait, 14, 5
	out   \wait, 17, 6
	out   \wait, 18, 7
	out   \wait, 19, 8
	out   \wait, 8, 9
	b     5f
	.word 0x4AF80416             # NCDT in a delay slot
5:	gap   \wait
	out   \wait, 20, 10
	out   \wait, 21, 11
	out   \wait, 22, 12
	.word 0x484AF800             # cfc2 $10, $31
	nop
	gap   \wait
	sw    $10, 52($19)
	cmd   \wait, 0x4A486012      # MVMVA rotation, vertex 0, no translation
	mfc2  $9, $25
	gap   \wait
	mfc2  $10, $26
	gap   \wait
	mfc2  $11, $27
	gap   \wait
	sw    $9, 56($19)
	sw    $10, 60($19)
	sw    $11, 64($19)
	mtc2  $9, $9
	mtc2  $10, $10
	mtc2  $11, $11
	nop
	nop
	gap   \wait
	b     5f
	.word 0x4AA80428             # SQR in a delay slot
5:	gap   \wait
	out   \wait, 25, 17
	out   \wait, 11, 18
	cmd   \wait, 0x4B70000C      # OP
	out   \wait, 27, 19
	out   \wait, 26, 20
	out   \wait, 9, 21
	cmd   \wait, 0x4A780010      # DPCS
	cmd   \wait, 0x4AF8002A      # DPCT
	out   \wait, 22, 22
	out   \wait, 20, 23
	b     5f
	mtc2  $9, $15                # a point pushed in a delay slot: twice if an interrupt repeats it
5:	gap   \wait
	out   \wait, 12, 24
	out   \wait, 13, 25
	out   \wait, 14, 26
	b     5f
	.word 0x4A180001             # RTPS in a delay slot
5:	gap   \wait
	out   \wait, 14, 27
	out   \wait, 13, 28
	out   \wait, 19, 29
	out   \wait, 16, 30
	cmd   \wait, 0x4B68002E      # AVSZ4
	mfc2  $9, $7
	nop
	gap   \wait
	mtc2  $9, $30
	nop
	gap   \wait
	mfc2  $10, $31
	gap   \wait
	sw    $9, 124($19)
	sw    $10, 128($19)
	lwc2  $15, 0($18)            # points pushed in front of a branch and in its delay slot
	b     5f
	lwc2  $15, 4($18)
5:	nop
	nop
	gap   \wait
	out   \wait, 13, 40
	out   \wait, 14, 41
	lw    $9, 8($18)
	nop
	mtc2  $9, $15
	b     5f
	nop
5:	gap   \wait
	out   \wait, 12, 42
	out   \wait, 14, 43
	b     5f
	.word 0x48C9A000             # ctc2 $9, $20: colour used from here on
5:	gap   \wait
	.word 0x484AA000             # cfc2 $10, $20
	nop
	gap   \wait
	sw    $10, 176($19)
	cmd   \wait, 0x4B08041B      # NCCS
	out   \wait, 22, 33
	cmd   \wait, 0x4B90003D      # GPF
	out   \wait, 25, 34
	cmd   \wait, 0x4BA0003E      # GPL
	out   \wait, 22, 35
	cmd   \wait, 0x4B280414      # CDP
	out   \wait, 22, 36
	cmd   \wait, 0x4A680029      # DCPL
	out   \wait, 22, 37
	out   \wait, 29, 38
	.word 0x484AF800             # cfc2 $10, $31
	nop
	gap   \wait
	sw    $10, 156($19)
	.endm
	.macro rounds wait, to
	move  $18, $21
	lui   $19, \to
	li    $22, ROUNDS
6:	round \wait
	addiu $18, $18, 32
	addiu $22, $22, -1
	bnez  $22, 6b
	addiu $19, $19, WORDS * 4
	.endm
	.macro start
	mtc2  $0, $12                # the same state before every run
	mtc2  $0, $13
	mtc2  $0, $14
	mtc2  $0, $16
	mtc2  $0, $17
	mtc2  $0, $18
	mtc2  $0, $19
	mtc2  $0, $8
	.word 0x48C0A000             # ctc2 $0, $20
	.endm

	start                        # with pauses
	rounds 1, 0x8003
	bal   packed                 # packed; the second pass is timed, with the code in the cache
	nop
	bal   compare
	nop
	sw    $0, 0x1124($16)        # timer 2: system clock, from 0
	bal   packed
	nop
	lw    $23, 0x1120($16)
	bal   compare
	nop
	li    $9, 599                # timer 1: every 599 clocks
	sw    $9, 0x1118($16)
	li    $9, 0x0058
	sw    $9, 0x1114($16)
	sw    $0, 0x1070($16)
	li    $9, 0x20
	sw    $9, 0x1074($16)
	lui   $9, 0x4000
	ori   $9, $9, 0x0401
	mtc0  $9, $12
	li    $24, 6
7:	bal   packed
	nop
	bal   compare
	nop
	addiu $24, $24, -1
	bnez  $24, 7b
	nop
	mtc0  $0, $12
	nop
	nop
	lw    $9, 0x1F00($17)
	nop
	sltiu $10, $9, 200
8:	bnez  $10, 8b                # no interrupts: nothing was tested
	nop
	lui   $18, 0x8003            # checksum of the results
	li    $10, ROUNDS * WORDS
	li    $12, 0
3:	lw    $11, 0($18)
	sll   $13, $12, 1
	addu  $12, $12, $13
	addu  $12, $12, $11
	addiu $10, $10, -1
	bnez  $10, 3b
	addiu $18, $18, 4
	sw    $23, 0x1004($17)
	sw    $9, 0x1008($17)
	sw    $12, 0x100C($17)
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
9:	b     9b
	nop

packed:	move  $25, $31
	start
	rounds 0, 0x8004
	jr    $25
	nop

compare: lui  $18, 0x8003
	lui   $19, 0x8004
	li    $10, ROUNDS * WORDS
4:	lw    $11, 0($18)
	lw    $12, 0($19)
	addiu $18, $18, 4
	bne   $11, $12, wrong
	addiu $19, $19, 4
	addiu $10, $10, -1
	bnez  $10, 4b
	sw    $0, -4($19)            # so that an old result cannot pass
	jr    $31
	nop
wrong:	sw    $18, 0x1F10($17)       # behind the word with the pauses; the packed one; where from
	sw    $11, 0x1F14($17)
	sw    $12, 0x1F18($17)
	sw    $24, 0x1F1C($17)
0:	b     0b
	nop

pause:	li    $15, 14
1:	bnez  $15, 1b
	addiu $15, $15, -1
	jr    $31
	nop

handler: lui  $26, 0x1F80
	li    $27, 0xFFDF
	sw    $27, 0x1070($26)
	lui   $26, 0x8000
	lw    $27, 0x1F00($26)
	nop
	addiu $27, $27, 1
	sw    $27, 0x1F00($26)
	mfc0  $27, $14
	nop
	jr    $27
	.word 0x42000010             # rfe

table:	.word 0x01F40FC0, 0x02BC0190, 0x0F9FFE70, 0xFC18FF38, 0x0F40   # rotation
	.word 120, -80, 5000                                          # translation
	.word 0x0800F800, 0x04000C00, 0x02000A00, 0xF9000700, 0x0600  # light
	.word 0x100, 0x180, 0x200                                     # background
	.word 0x07000900, 0x01000300, 0x0A000200, 0x02000400, 0x0B00  # light colour
	.word 0x800, 0x400, 0x600                                     # far colour
	.word 160 << 16, 120 << 16, 320, -0x1000, 0x01400000, 0x155, 0x100
end:
