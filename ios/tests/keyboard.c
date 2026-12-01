#include "../Nightjar/Keyboard.h"
#include <assert.h>
int main(void){
    assert(nj_key_vk(4)=='A');assert(nj_key_vk(29)=='Z');
    assert(nj_key_vk(30)=='1');assert(nj_key_vk(39)=='0');
    assert(nj_key_vk(58)==0x70);assert(nj_key_vk(69)==0x7b);
    assert(nj_key_vk(224)==0xa2);assert(nj_key_vk(228)==0xa3);
    assert(nj_key_vk(79)==0x27);assert(nj_key_vk(88)==0x0d);
    assert(nj_key_vk(0)==0);assert(nj_key_vk(0xffff)==0);
}
