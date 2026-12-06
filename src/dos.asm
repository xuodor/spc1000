;;; IOCS
MSAVE:      EQU 00B6H
FLOAD:      EQU 0114H
MLOAD:      EQU 0134H
SPPRT:      EQU 0862H
ACCPRT:     EQU 0864H
FILMOD:     EQU 1396H
FILNAM:     EQU 1397H
MTBYTE:     EQU 13A8H
MTADRS:     EQU 13AAH
MTEXEC:     EQU 13ACH
PROTCT:     EQU 13AEH
DEPRT:      EQU 07F3H
CR2:        EQU 0823H
PRTSDC:     EQU 07E1H
CKSMF1:     EQU 11E3H
FILEER:     EQU 183EH
CKSUM:      EQU 039EH
WRITEM:     EQU 0375H
WAITR:      EQU 03C4H
MON:        EQU 0450H

;;; BASIC
BREAK:      EQU 16A2H
SERROR:     EQU 173AH
BCFTCH:     EQU 25C4H
LOADST:     EQU 389EH
ROPEN:      EQU 38F4H
LDINGM:     EQU 3A49H
STREXX:     EQU 459DH

;;; DOS command types
SD_SAVE:     EQU 0D3H
SD_LOAD:     EQU 0D4H
SD_DIR:      EQU 0D5H
SD_DEL:      EQU 0D6H
SD_FILNAM:   EQU 0D7H
SD_ABORT:    EQU 0D8H

    incbin 'src/spcall.rom'

;;; Rewrite cassette IOCS to speed up read/write
;;; Adopts the routine used by CP/M
    seek 0080H
    org  0080H
FSAVE:
    DI
    PUSH DE
    PUSH BC
    PUSH HL
    CALL SENDFN
    LD D,SD_SAVE
    CALL WRCMD

    CALL CR2
    LD DE,WRITEM
    CALL DEPRT
    LD DE,FILNAM
    CALL DEPRT

    LD HL,FILMOD
    LD BC,0080H
    CALL CKSUM
    CALL SAVE
    JP CLOAD4

    DEFS MSAVE-$,0

    seek MSAVE
    org MSAVE
;; MSAVE:
    DI
    PUSH DE
    PUSH BC
    PUSH HL

    LD HL,(MTBYTE)
    PUSH HL
    POP BC
    LD HL,(MTADRS)
    LD A,B
    OR C
    JR Z,SAVE4
    CALL CKSUM
    CALL SAVE
    JP CLOAD4

SAVE:
    PUSH DE
    PUSH HL
SAVE1:
    LD D,(HL)
    CALL WRDAT
    LD A,80H
    IN A,(0)
    AND 12H
    JR NZ,SAVE2

    LD D,SD_ABORT
    CALL WRCMD
    SCF
    JR SAVE4
SAVE2:
    INC HL
    DEC BC
    LD A,B
    OR C
    JR NZ,SAVE1

    LD HL,(CKSMF1)
    LD D,H
    CALL WRDAT
    LD D,L
    CALL WRDAT
SAVE4:
    POP HL
    POP DE
    RET

;;; Receive resp in FIB format
RLOAD:
    DI
    PUSH DE
    PUSH BC
    PUSH HL
    JR FLOAD0

DEFS FLOAD-$, 0

    seek FLOAD
    org  FLOAD
;;; FLOAD:
    DI
    PUSH DE
    PUSH BC
    PUSH HL

    CALL SENDFN
    LD D,SD_LOAD
    CALL WRCMD

FLOAD0:
    LD BC,0080H
    LD HL,FILMOD
    JR CLOAD

    DEFS MLOAD-$, 0

    seek MLOAD
    org MLOAD
;;; MLOAD:
    DI
    PUSH DE
    PUSH BC
    PUSH HL
    LD HL,(MTBYTE)
    PUSH HL
    POP BC
    LD HL,(MTADRS)
    LD A,B
    OR C
    JR Z,CLOAD4

CLOAD:
    PUSH HL
    LD HL,0000H
    LD (CKSMF1),HL
    POP HL
CLOAD1:
    CALL VBLOAD
    JP C,CLOAD5
    LD (HL),A
    INC HL
    DEC BC
    LD A,B
    OR C
    JR NZ,CLOAD1

    LD HL,(CKSMF1)
    CALL RDDAT
    JR C,CLOAD5
    LD E,A
    CALL RDDAT
    JR C,CLOAD5
    CP L
    JR NZ,CLOAD3
    LD A,E
    CP H
    JR NZ,CLOAD3
CLOAD4:
    XOR A
    POP HL
    POP BC
    POP DE
    EI
    RET
CLOAD3:
    LD A,1
    SCF
    JR CLOAD4
CLOAD5:
    LD D,SD_ABORT
    CALL WRCMD
    LD A,2
    SCF
    JR CLOAD4

;;; Read one byte and update checksum
VBLOAD:
    CALL SHFTBRK
    RET C
    CALL RDDAT
    PUSH HL
    LD HL,(CKSMF1)
    LD A,D
VBLOAD1:
    SRL A
    JR NC,VBLOAD2
    INC HL
    JR VBLOAD1
VBLOAD2:
    OR A
    JR NZ,VBLOAD1

    LD (CKSMF1),HL
    POP HL
    LD A,D
    RET

;;; Send file name. Used by load/save/del
SENDFN:
    PUSH DE
    PUSH HL
    LD D,SD_FILNAM
    CALL WRCMD
    LD HL,FILNAM
WRFILN1:
    LD D,(HL)
    CALL WRDAT
    LD A,D
    OR A
    JR Z,WRFILN2
    INC HL
    JR WRFILN1
WRFILN2:
    POP HL
    POP DE
    RET

;;; Read one byte from disk
RDDAT:
    PUSH BC
    LD BC,0B002H
    LD A,20H
    OUT (C),A
CHKDAV:
    IN A,(C)
    AND 1H
    JR Z,CHKDAV

    XOR A
    OUT (C),A

    LD C,01H
    IN D,(C)

    LD C,02H
    LD A,40H
    OUt (C),A
CHKDAV1:
    IN A,(C)
    AND 1H
    JR NZ,CHKDAV1

    XOR A
    OUT (C),A

    POP BC
    RET

;; Write a command byte to disk
WRCMD:
    PUSH BC
    LD BC,0B002H
    LD A,80H
    OUT (C),A
    JR CHKRFD

;; Write one data byte to disk
WRDAT:
    PUSH BC
    LD BC,0B002H
CHKRFD:
    IN A,(C)
    AND 2H
    JR Z,CHKRFD

    XOR A
    OUT (C),A

    LD C,0H
    OUT (C),D

    LD C,2H
    LD A,10H
    OUT (C),A
CHKDAC:
    IN A,(C)
    AND 4H
    JR Z,CHKDAC

    XOR A
    OUT (C),A
CHKDAC1:
    IN A,(C)
    AND 4H
    JR NZ,CHKDAC1
    POP BC
    RET

;; Check if Shift+Break is pressed
;; Set Carry flag if so
SHFTBRK:
    LD A,80H
    IN A,(0)
    AND 12H
    RET NZ
    SCF
    RET

    DEFS WRITEM-$, 0

    seek WAITR
    org WAITR

;;; Directory list
DIR:
    INC HL
    PUSH DE
    LD D,SD_DIR
    CALL WRCMD
    POP DE

    CALL RLOAD
    CALL MLOAD

    LD A,(FILNAM)
    OR A
    RET Z

    ;; file list
    PUSH HL
    PUSH BC
    LD HL,(MTADRS)
DIROUTF:
    LD B,8
DIR8CH:
    LD A,(HL)
    INC HL
    OR A
    JR Z,DIRSPC
    CALL ACCPRT
    DEC B
    JR DIR8CH

DIRSPC:
    CALL SPPRT
    DJNZ DIRSPC

    ;; Additional zero indicates the end of the list
    LD A,(HL)
    OR A
    JR NZ,DIROUTF

    ;; More files?
    LD A,(FILNAM)
    CP 0FFh
    JR NZ,DIR5
    LD DE,MOREMSG
    CALL DEPRT
DIR5:
    POP BC
    POP HL
    RET

MOREMSG:
    DEFM '(...)'
    DEFB 0

DEL:
    LD B,H
    LD C,L

    CALL BCFTCH
    DEC BC
    OR A
    JP Z,SERROR                 ; Need a filename
    CP 3AH                      ; :
    JP Z,SERROR

    CALL STREXX
    OR A
    JP Z,SERROR

    PUSH BC
    LD B,0
    LD C,A
    EX DE,HL
    LD DE,FILNAM
    LDIR
    XOR A
    LD (DE),A

    CALL SENDFN
    LD D,SD_DEL
    CALL WRCMD
    CALL RLOAD

    POP BC
    LD A,(PROTCT)
    OR A
    JP NZ,FILEER

    LD H,B
    LD L,C
    RET

    DEFS MON-$,0

;;; Remap keyboard to modern layout
    seek 1311H
    org  1311H
    DEFB 27H                    ; COLON -> SQUOTE
    seek 1320H
    org  1320H
    DEFB 60H                    ; -> TICK (60)
    seek 1331H
    org  1331H
    DEFB 7CH                    ; -> VBAR
    seek 1341H
    org  1341H
    DEFB 5DH                    ; -> CBRACKET
    seek 1346H
    org  1346H
    DEFB 3DH                    ; -> EQUAL (3D)
    seek 1350H
    org  1350H
    DEFB 7FH                    ;
    DEFB 29H                    ; -> CPAREN
    DEFB 3AH                    ; PLUS -> COLON

    seek 1355H
    org  1355H
    DEFB 28H                    ; -> OPAREN
    seek 1359H
    org  1359H
    DEFB 22H                    ; ASTERISK -> DQOUTE

    seek 135dH
    org  135dH
    DEFB 2AH                    ; -> ASTERISK
    seek 1365H
    org  1365H
    DEFB 26H                    ; -> AMPERSAND
    seek 1368H
    org  1368H
    DEFB 7EH                    ; -> TILDE (7E)
    seek 136DH
    org  136DH
    DEFB 5EH                    ; -> ^

    seek 1379H
    org  1379H
    DEFB 5CH                    ; -> BACKSLASH
    seek 138DH
    org  138DH
    DEFB 40H                    ; -> ALPHA (40)
    DEFB 2BH                    ; -> PLUS (2B)

;;; Repurpose LET to DIR
    seek 2F98H
    org 2F98H
    DEFW DIR

;;; Define DEL entry point
    seek 2FCEH
    org 2FCEH
    DEFW DEL

;;;
;;; Modification in HU-Basic interpreter
;;;

;;; Ensure LOAD always comes with a filename.
;;; Otherwise show an error.
    seek 3877H
    org 3877H
    OR A
    JR Z,LFNERR
    CP 03Ah
    JR Z,LFNERR

;;; Init FILNAM from the command param
    seek 3892H
    org 3892H
    LD DE,FILNAM

;;; Display error msg/filename after loading
    seek LOADST
    org LOADST
    CALL FLOAD
    JP C, BREAK
    CALL CR2
    LD A, (FILMOD)
    OR A
    JR NZ,LOADST1
    CALL LOADST2
    SCF
    RET
LOADST1:
    LD DE,LDINGM
    LD A,B
    LD B,8
    CALL PRTSDC
    LD B,A
LOADST2:
    LD DE,FILNAM
    CALL DEPRT
    CALL CR2
    RET
LFNERR:
    JP SERROR

    DEFS ROPEN-$,0

;;; Disable LOAD? command
    seek 3939H
    org 3939H
    NOP

;;; Rename LET to DIR
    seek 679BH
    org 679BH
    DEFB 44H, 49H, 0D2H         ; DIR

;;; Add DEL cmd
;;; ERROR -> ERM shortened
    seek 680CH
    org 680CH
    DEFB 44H, 45H, 0CCH         ; DEL
    DEFB 45H, 52H, 0CDH         ; ERM
