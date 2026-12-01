#pragma once
#include <stdint.h>
// GCKeyCode is the USB HID keyboard usage. The wire protocol takes Windows VKs.
static inline uint16_t nj_key_vk(uint32_t hid) {
  if (hid >= 4 && hid <= 29)
    return (uint16_t)('A' + hid - 4);
  if (hid >= 30 && hid <= 38)
    return (uint16_t)('1' + hid - 30);
  if (hid >= 58 && hid <= 69)
    return (uint16_t)(0x70 + hid - 58);
  if (hid >= 89 && hid <= 97)
    return (uint16_t)(0x61 + hid - 89);
  switch (hid) {
  case 39:
    return '0';
  case 40:
    return 0x0d;
  case 41:
    return 0x1b;
  case 42:
    return 8;
  case 43:
    return 9;
  case 44:
    return 0x20;
  case 45:
    return 0xbd;
  case 46:
    return 0xbb;
  case 47:
    return 0xdb;
  case 48:
    return 0xdd;
  case 49:
    return 0xdc;
  case 51:
    return 0xba;
  case 52:
    return 0xde;
  case 53:
    return 0xc0;
  case 54:
    return 0xbc;
  case 55:
    return 0xbe;
  case 56:
    return 0xbf;
  case 57:
    return 0x14;
  case 70:
    return 0x2c;
  case 71:
    return 0x91;
  case 72:
    return 0x13;
  case 73:
    return 0x2d;
  case 74:
    return 0x24;
  case 75:
    return 0x21;
  case 76:
    return 0x2e;
  case 77:
    return 0x23;
  case 78:
    return 0x22;
  case 79:
    return 0x27;
  case 80:
    return 0x25;
  case 81:
    return 0x28;
  case 82:
    return 0x26;
  case 83:
    return 0x90;
  case 84:
    return 0x6f;
  case 85:
    return 0x6a;
  case 86:
    return 0x6d;
  case 87:
    return 0x6b;
  case 88:
    return 0x0d;
  case 98:
    return 0x60;
  case 99:
    return 0x6e;
  case 224:
    return 0xa2;
  case 225:
    return 0xa0;
  case 226:
    return 0xa4;
  case 227:
    return 0x5b;
  case 228:
    return 0xa3;
  case 229:
    return 0xa1;
  case 230:
    return 0xa5;
  case 231:
    return 0x5c;
  default:
    return 0;
  }
}
