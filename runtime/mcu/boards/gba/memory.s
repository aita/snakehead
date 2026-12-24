@ SPDX-License-Identifier: MIT
@ memcpy and memset by words, in ARM code in the fast RAM: newlib's small build has them by bytes.
    .syntax unified
    .cpu arm7tdmi
    .section .fast.memory, "ax", %progbits
    .arm
    .align 2

@ void *memcpy(void *to (r0), const void *from (r1), size_t n (r2))
    .global memcpy
    .type memcpy, %function
memcpy:
    mov r3, r0                  @ r0 stays the result
    eor ip, r0, r1
    tst ip, #3
    bne 5f                      @ never both on a word: by bytes
1:  tst r3, #3                  @ bytes up to a word
    beq 2f
    subs r2, r2, #1
    bxlo lr
    ldrb ip, [r1], #1
    strb ip, [r3], #1
    b 1b
2:  subs r2, r2, #32
    blo 4f
    push {r4-r10}
3:  ldm r1!, {r4-r10, ip}
    stm r3!, {r4-r10, ip}
    subs r2, r2, #32
    bhs 3b
    pop {r4-r10}
4:  adds r2, r2, #28            @ n - 4 of what is left
    bmi 6f
7:  ldr ip, [r1], #4
    str ip, [r3], #4
    subs r2, r2, #4
    bpl 7b
6:  add r2, r2, #4              @ 0 to 3 bytes
5:  subs r2, r2, #1
    ldrbhs ip, [r1], #1
    strbhs ip, [r3], #1
    bhi 5b
    bx lr
    .size memcpy, . - memcpy

@ void *memset(void *to (r0), int byte (r1), size_t n (r2))
    .global memset
    .type memset, %function
memset:
    mov r3, r0
    and r1, r1, #0xff
    orr r1, r1, r1, lsl #8
    orr r1, r1, r1, lsl #16
1:  tst r3, #3
    beq 2f
    subs r2, r2, #1
    bxlo lr
    strb r1, [r3], #1
    b 1b
2:  subs r2, r2, #32
    blo 4f
    push {r4-r9}
    mov r4, r1
    mov r5, r1
    mov r6, r1
    mov r7, r1
    mov r8, r1
    mov r9, r1
    mov ip, r1
3:  stm r3!, {r1, r4-r9, ip}
    subs r2, r2, #32
    bhs 3b
    pop {r4-r9}
4:  adds r2, r2, #28
    bmi 6f
7:  str r1, [r3], #4
    subs r2, r2, #4
    bpl 7b
6:  add r2, r2, #4
5:  subs r2, r2, #1
    strbhs r1, [r3], #1
    bhi 5b
    bx lr
    .size memset, . - memset
