#include <stdlib.h>
#include <string.h>
#include <glob.h>
#include <stdio.h>

#include "diskio.h"
#include "sysdep.h"

#define DOSCMD_SAVE 0xd3
#define DOSCMD_LOAD 0xd4
#define DOSCMD_DIR 0xd5
#define DOSCMD_DEL  0xd6
#define DOSCMD_FILNAM 0xd7
#define DOSCMD_ABORT 0xd8

// Disk drive -> SPC-1000 control signal
#define FAC  0x04
#define FFD  0x02
#define DAV  0x01
#define DISK_WMASK (FFD|FAC|DAV)

// SPC-1000 -> Disk drive control signal
#define ATN  0x80
#define DAC  0x40
#define RFD  0x20
#define FAV  0x10
#define DISK_RMASK (ATN|RFD|FAV|DAC)

#define DS_NONE     0
#define DS_WAITFAV  2
#define DS_RECVRDY  2
#define DS_WAITFAV0  3
#define DS_WAITRFD  4
#define DS_WAITSACK  4
#define DS_WAITDAC  5
#define DS_WAITDAC0  6

byte ctrls;
byte buf[1024];
byte disk_filename[16];
int bp;  /* position in |buf| */
int dat_len;  /* data len to send in |buf| */
int dat_left; /* data len left to receive/send */
bool disk_atn;
int disk_cmd;

int disk_state;
int disk_next_state;

FILE *disk_fp;

void disk_process_cmd(byte cmd);
void disk_process_save();
void disk_update_state(byte bits);
void disk_build_list();
void disk_build_resp(byte success, char *msg);
uint16_t disk_checksum(byte* buf, int nbytes);

void disk_init() {
  ctrls = FFD;
  disk_state = DS_RECVRDY;
  disk_next_state = DS_NONE;
  disk_fp = NULL;
  disk_atn = 0;
  disk_cmd = 0;
}

void disk_write(int port, byte value) {
  if (port == 0xb002) {
    disk_update_state((ctrls & DISK_WMASK) | (value & DISK_RMASK));
  } else if (port == 0xb000 && disk_state == DS_RECVRDY) {
    //printf("disk: write-data:(%04x, %02x(%c)) ctrls:%02x state:%d pos:%d cmd:%d\n",    port, value, (0x20<value&&value<0x80 ? value : '-'), ctrls, disk_state, bp, disk_atn);
    if (disk_atn) { /* command */
      disk_process_cmd(value);
      bp = 0;
      disk_atn = 0;
    } else {
      // Data (either filename or actual payload)
      buf[bp++] = value;
      if (disk_cmd == DOSCMD_SAVE) {
        disk_process_save();
      } else if (disk_cmd == DOSCMD_FILNAM && value == 0) {
        strcpy(disk_filename, buf);
        strcat(disk_filename, ".SPC");
        //printf("disk: file:[%s]\n", disk_filename);
      }
    }

    ctrls &= ~FFD;
    ctrls |= FAC;
    disk_state = DS_WAITFAV0;
  }
}

byte disk_read(int port) {
  if (port == 0xb002) {
    //printf("disk:  read:%04x ctrls:%02x state:%d pos:%d\n",      port, ctrls, disk_state, bp);    fflush(stdout);
    return (ctrls & DISK_WMASK);
  } else {
    //printf("disk:  read:%04x ctrls:%02x state:%d pos:%d data:%02x len:%d left:%d fp:%p\n", port, ctrls, disk_state, bp, buf[bp], dat_len, dat_left, disk_fp); fflush(stdout);
    // assert port == 0xb001
    // assert disk_state == DS_WAITDAC (DS_SENDRDY too? )
    byte res = buf[bp++];
    if (bp == dat_len) {
      dat_left -= dat_len;
      if (dat_left > 0) {
        dat_len = fread(buf, 1, 1024, disk_fp);
      } else {
        // All was sent. Close the file and update disk state.
        // disk_fp may be NULL for DIR which has the data built in memory.
        if (disk_fp) {
          fclose(disk_fp);
          disk_fp = NULL;
        }
        ctrls = FFD;
        disk_state = DS_RECVRDY; // ready to receive a new cmd
        bp = 0;
        //printf("disk:  load complete\n"); fflush(stdout);
      }
    }
    return res;
  }
}

void disk_process_cmd(byte cmd) {
  if (cmd == DOSCMD_FILNAM) {
    disk_cmd = cmd;
    disk_next_state = DS_WAITFAV;
  } else if (cmd == DOSCMD_DIR) {
    disk_build_list();
    disk_next_state = DS_WAITRFD;
  } else if (cmd == DOSCMD_LOAD) {
    if (!disk_filename[0]) {
      disk_build_resp(2, "FILE NOT FOUND");
    } else {
      disk_fp = ext_fopen(disk_filename, "rb");
      if (!disk_fp) {
        disk_build_resp(1, "CANNOT OPEN FILE");
      } else {
        fseek(disk_fp, 0, SEEK_END);
        dat_left = ftell(disk_fp);
        fseek(disk_fp, 0, SEEK_SET);
        dat_len = fread(buf, 1, 1024, disk_fp);
        disk_next_state = DS_WAITRFD;
      }
    }
  } else if (cmd == DOSCMD_SAVE) {
    // Save is followed directly by the file body.
    disk_next_state = DS_WAITFAV;
    disk_cmd = cmd;
    // TODO: Handle ext_fopen failure.
  } else if (cmd == DOSCMD_DEL) {
    if (disk_filename[0]) {
      ext_remove(disk_filename);
      // check result
    }
    disk_cmd = 0;
    disk_build_resp(0, NULL);
  } else if (cmd == DOSCMD_ABORT) {
    if (disk_fp) {
      fclose(disk_fp);
      disk_fp = NULL;
      if (disk_cmd == DOSCMD_SAVE) ext_remove(disk_filename);
    }
    disk_cmd = 0;
    disk_next_state = DS_WAITFAV;
    bp = 0;
  }
}

void disk_process_save() {
  if (dat_left == 0 && bp == 0x82) {
    dat_left = buf[18]+buf[19]*256 + 2;  // actual len + checksum
    //printf("writing body:%s len:%d\n", disk_filename, dat_left);    fflush(stdout);

    // Write FIB, and ready for the body.
    disk_fp = ext_fopen(disk_filename, "wb");
    fwrite(buf, 1, bp, disk_fp);
    bp = 0;
  } else if (dat_left && (bp == dat_left || bp == 1024)) {
    //printf("writing body %d received. %d left\n", bp, dat_left);    fflush(stdout);
    dat_left -= bp;
    fwrite(buf, 1, bp, disk_fp);
    if (dat_left == 0) {
      // payload complete.
      fclose(disk_fp);
      disk_fp = NULL;
      bp = 0;
      dat_left = 0;
      //printf("file save completed\n");    fflush(stdout);
    }
  }
}
void disk_update_state(byte bits) {
  ctrls = bits;

  if (disk_state == DS_RECVRDY) {
    if (ctrls & ATN) disk_atn = 1;
    // With FAV, read data at next disk_write(0xb000, data)
    // Otherwise it could be ATN preceding command signal.
    // No action needs to be taken here.
  } else if (disk_state == DS_WAITFAV0 && !(ctrls & FAV)) {
    ctrls &= ~FAC;

    if (disk_next_state != DS_NONE) {
      disk_state = disk_next_state;
      disk_next_state = DS_NONE;
      if (disk_state == DS_RECVRDY) {
        ctrls |= FFD;
      }
    } else {
      ctrls |= FFD;
      disk_state = DS_RECVRDY;
    }

  } else if (disk_state == DS_WAITRFD && (ctrls & RFD)) {
    ctrls |= DAV;
    disk_state = DS_WAITDAC;
  } else if (disk_state == DS_WAITDAC && (ctrls & DAC)) {
    ctrls &= ~DAV;
    disk_state = DS_WAITDAC0;
  } else if (disk_state == DS_WAITDAC0 && !(ctrls & DAC)) {
    disk_state = DS_WAITRFD;
  }
  //printf("disk: new-state:%d, ctrls:%02x\n", disk_state, ctrls);    fflush(stdout);
}

void disk_build_list() {
  /* fcb + checksum. The code in the extension area can be */
  /* found in fcb.asm. */
  byte fcb[0x80 + 2] = {
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x3a, 0x00, 0x3a, 0x97, 0x13, 0xb7, 0xc8, 0x2a,
    0xaa, 0x13, 0xc5, 0x06, 0x08, 0x7e, 0x23, 0xb7,
    0x28, 0x06, 0xcd, 0x64, 0x08, 0x05, 0x18, 0xf5,
    0xcd, 0x62, 0x08, 0x10, 0xfb, 0x7e, 0xb7, 0x20,
    0xea, 0x3a, 0x97, 0x13, 0xfe, 0xff, 0x20, 0x06,
    0x28, 0x2e, 0x2e, 0x2e, 0x29, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00
  };

  byte body[0x100 + 2]; /* body + checksum */
  byte *outp = body;
  glob_t globbuf;
  size_t maxbody = 0x100; /* 0200h - 02ffh */
  uint16_t body_len;
  int nfiles = 0;

  memset(body, 0, 0x100 + 2);

  int result = glob("*.SPC", 0, 0, &globbuf);
  if (result == 0) {
    nfiles = globbuf.gl_pathc;
    for (int i = 0; i < nfiles; ++i) {
      char n[16];
      strcpy(n, globbuf.gl_pathv[i]);
      n[strlen(n)-4] = '\0'; /* remove .ext */
      n[7] = '\0'; /* truncate up to 7 chars */

      /* +2 for extra null at the end of the list */
      if ((outp-body)+strlen(n)+2 <= maxbody) {
        strncpy((char*)outp, n, 7);
        outp += strlen(n);
        *outp++ = 0;
      } else {
        nfiles = 0xff;  /* Not all files are returned */
        break;
      }
    }
    globfree(&globbuf);
  }

  body_len = outp - body + 1; /* extra zero at the end */
  uint16_t bcs = disk_checksum(body, body_len);
  body[body_len  ] = bcs / 256;
  body[body_len+1] = bcs % 256;

  fcb[0] = 0x01; /* attr (FILMOD) */
  fcb[1] = (byte) nfiles; /* file # (FILNAM) */
  fcb[18] = body_len % 256; /* length (MTBYTE) */
  fcb[19] = body_len / 256;
  fcb[20] = 0x75;  /* start addr (MTADRS) */
  fcb[21] = 0x02;
  fcb[22] = 0xb0;  /* exec point (MTEXEC) */
  fcb[23] = 0x13;
  uint16_t fcs = disk_checksum(fcb, 0x80);
  fcb[0x80] = fcs / 256; /* maybe swap? */
  fcb[0x81] = fcs % 256;

  /* Setup buffer to send, and size */
  memcpy(buf, fcb, 0x80+2);
  memcpy(buf+0x80+2, body, body_len + 2);
  dat_left = dat_len = 0x80+2 + body_len+2;
  bp = 0;
//  printf("disk: dir data ready files:%d left:%d len:%d\n", nfiles, dat_left, dat_len);
}

void disk_build_resp(byte res, char *msg) {
  memset(buf, 0, 0x80);
  buf[0x18] = res; /* (PROTCT) */
  if (msg) strcpy(buf+1, msg);
  uint16_t fcs = disk_checksum(buf, 0x80);
  buf[0x80] = fcs / 256; /* maybe swap? */
  buf[0x81] = fcs % 256;

  /* Setup buffer to send, and size */
  dat_len = dat_left = 0x80+2;
  bp = 0;
  disk_next_state = DS_WAITRFD;
}

uint16_t disk_checksum(byte* buf, int nbytes) {
  uint16_t res = 0;
  for (int i = 0; i < nbytes; ++i) {
    for (int k = 0; k < 8; ++k)
      if ((buf[i] >> k) & 0x1) ++res;
  }
  return res;
}
