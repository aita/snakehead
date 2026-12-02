// CPython's random: MT19937 seeded by init_by_array, random() = genrand_res53
pub struct Mt { mt: [u32; 624], mti: usize }
impl Mt {
    pub fn new(key0: u32) -> Mt {
        let mut m = Mt { mt: [0; 624], mti: 624 };
        m.mt[0] = 19650218;
        for i in 1..624 { m.mt[i] = 1812433253u32.wrapping_mul(m.mt[i - 1] ^ (m.mt[i - 1] >> 30)).wrapping_add(i as u32); }
        let key = [key0];
        let (mut i, mut j) = (1usize, 0usize);
        for _ in 0..624 {
            m.mt[i] = (m.mt[i] ^ (m.mt[i - 1] ^ (m.mt[i - 1] >> 30)).wrapping_mul(1664525)).wrapping_add(key[j]).wrapping_add(j as u32);
            i += 1; j += 1;
            if i >= 624 { m.mt[0] = m.mt[623]; i = 1; }
            if j >= key.len() { j = 0; }
        }
        for _ in 0..623 {
            m.mt[i] = (m.mt[i] ^ (m.mt[i - 1] ^ (m.mt[i - 1] >> 30)).wrapping_mul(1566083941)).wrapping_sub(i as u32);
            i += 1;
            if i >= 624 { m.mt[0] = m.mt[623]; i = 1; }
        }
        m.mt[0] = 0x80000000;
        m
    }
    fn next_u32(&mut self) -> u32 {
        if self.mti >= 624 {
            let mag = |y: u32| if y & 1 != 0 { 0x9908b0dfu32 } else { 0 };
            for kk in 0..624 {
                let y = (self.mt[kk] & 0x80000000) | (self.mt[(kk + 1) % 624] & 0x7fffffff);
                self.mt[kk] = self.mt[(kk + 397) % 624] ^ (y >> 1) ^ mag(y);
            }
            self.mti = 0;
        }
        let mut y = self.mt[self.mti];
        self.mti += 1;
        y ^= y >> 11; y ^= (y << 7) & 0x9d2c5680; y ^= (y << 15) & 0xefc60000; y ^= y >> 18;
        y
    }
    pub fn random(&mut self) -> f64 {
        let a = self.next_u32() >> 5;
        let b = self.next_u32() >> 6;
        (a as f64 * 67108864.0 + b as f64) * (1.0 / 9007199254740992.0)
    }
}
