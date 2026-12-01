//! Apple codec configuration shared by the iOS and macOS VideoToolbox frontends.

/// Minimal ISO BMFF `av1C` codec configuration record built from an AV1 temporal unit's Sequence
/// Header OBU (`obu_type == 1`), used to construct `CMVideoFormatDescription` for `'av01'`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Av1ConfigRecord {
    pub seq_profile: u8,
    pub seq_level_idx_0: u8,
    pub seq_tier_0: u8,
    pub high_bitdepth: bool,
    pub twelve_bit: bool,
    pub monochrome: bool,
    pub chroma_subsampling_x: bool,
    pub chroma_subsampling_y: bool,
    pub chroma_sample_position: u8,
    pub bytes: Vec<u8>,
}

/// Reads an unsigned LEB128 integer from `data` (at most 8 bytes, per AV1 spec §4.10.5).
fn read_leb128(data: &[u8]) -> Option<(usize, usize)> {
    let mut value: u64 = 0;
    for (i, &byte) in data.iter().take(8).enumerate() {
        value |= u64::from(byte & 0x7F) << (i * 7);
        if byte & 0x80 == 0 {
            return usize::try_from(value).ok().map(|v| (v, i + 1));
        }
    }
    None
}

/// MSB-first bounds-checked bit reader for AV1 Sequence Header OBUs (§5.5.1 / §5.5.2).
struct BitReader<'a> {
    data: &'a [u8],
    bit_pos: usize,
}

impl<'a> BitReader<'a> {
    const fn new(data: &'a [u8]) -> Self {
        Self { data, bit_pos: 0 }
    }

    fn read_bit(&mut self) -> Option<bool> {
        let byte_idx = self.bit_pos / 8;
        let byte = *self.data.get(byte_idx)?;
        let shift = 7 - (self.bit_pos % 8);
        self.bit_pos += 1;
        Some(((byte >> shift) & 1) != 0)
    }

    fn read_bits(&mut self, count: usize) -> Option<u32> {
        debug_assert!(count <= 32);
        let mut value = 0u32;
        for _ in 0..count {
            value = (value << 1) | u32::from(self.read_bit()?);
        }
        Some(value)
    }

    fn skip_bits(&mut self, count: usize) -> Option<()> {
        let end = self.bit_pos.checked_add(count)?;
        if end > self.data.len().saturating_mul(8) {
            return None;
        }
        self.bit_pos = end;
        Some(())
    }

    /// Reads an AV1 unsigned variable-length code `uvlc()` (§4.10.3).
    fn read_uvlc(&mut self) -> Option<u32> {
        let mut leading_zeros = 0usize;
        while !self.read_bit()? {
            leading_zeros += 1;
        }
        if leading_zeros >= 32 {
            return Some(u32::MAX);
        }
        let value = self.read_bits(leading_zeros)?;
        Some(value.wrapping_add((1u32 << leading_zeros) - 1))
    }
}

struct ParsedSeqHeader {
    seq_profile: u8,
    seq_level_idx_0: u8,
    seq_tier_0: u8,
    high_bitdepth: bool,
    twelve_bit: bool,
    monochrome: bool,
    chroma_subsampling_x: bool,
    chroma_subsampling_y: bool,
    chroma_sample_position: u8,
}

/// Parses an AV1 Sequence Header OBU payload per AV1 Bitstream Specification §5.5.1–§5.5.5.
fn parse_av1_sequence_header(payload: &[u8]) -> Option<ParsedSeqHeader> {
    let mut br = BitReader::new(payload);
    let seq_profile = br.read_bits(3)? as u8;
    if seq_profile > 2 {
        return None;
    }
    let _still_picture = br.read_bit()?;
    let reduced_still = br.read_bit()?;

    let (seq_level_idx_0, seq_tier_0) = if reduced_still {
        (br.read_bits(5)? as u8, 0u8)
    } else {
        let timing_info_present = br.read_bit()?;
        let mut decoder_model_info_present = false;
        let mut buffer_delay_length_minus_1 = 0usize;
        if timing_info_present {
            br.skip_bits(64)?; // num_units_in_display_tick(32) + time_scale(32)
            if br.read_bit()? {
                // equal_picture_interval -> num_ticks_per_picture_minus_1
                let _ = br.read_uvlc()?;
            }
            decoder_model_info_present = br.read_bit()?;
            if decoder_model_info_present {
                buffer_delay_length_minus_1 = br.read_bits(5)? as usize;
                br.skip_bits(32 + 5 + 5)?;
            }
        }
        let initial_display_delay_present = br.read_bit()?;
        let operating_points_cnt_minus_1 = br.read_bits(5)? as usize;
        let mut level_0 = 0u8;
        let mut tier_0 = 0u8;
        for i in 0..=operating_points_cnt_minus_1 {
            br.skip_bits(12)?; // operating_point_idc
            let level = br.read_bits(5)? as u8;
            let tier = if level > 7 { br.read_bits(1)? as u8 } else { 0 };
            if i == 0 {
                level_0 = level;
                tier_0 = tier;
            }
            if decoder_model_info_present && br.read_bit()? {
                let n = buffer_delay_length_minus_1 + 1;
                br.skip_bits(n * 2 + 1)?;
            }
            if initial_display_delay_present && br.read_bit()? {
                br.skip_bits(4)?; // initial_display_delay_minus_1
            }
        }
        (level_0, tier_0)
    };

    let frame_width_bits_minus_1 = br.read_bits(4)? as usize;
    let frame_height_bits_minus_1 = br.read_bits(4)? as usize;
    br.skip_bits((frame_width_bits_minus_1 + 1) + (frame_height_bits_minus_1 + 1))?;

    let frame_id_numbers_present = if reduced_still { false } else { br.read_bit()? };
    if frame_id_numbers_present {
        br.skip_bits(4 + 3)?; // delta_frame_id_length_minus_2 + additional_frame_id_length_minus_1
    }
    // use_128x128_superblock(1) + enable_filter_intra(1) + enable_intra_edge_filter(1)
    br.skip_bits(3)?;

    if !reduced_still {
        // enable_interintra_compound, enable_masked_compound, enable_warped_motion, enable_dual_filter
        br.skip_bits(4)?;
        let enable_order_hint = br.read_bit()?;
        if enable_order_hint {
            br.skip_bits(2)?; // enable_jnt_comp, enable_ref_frame_mvs
        }
        let seq_force_screen_content_tools = if br.read_bit()? { 2 } else { br.read_bits(1)? };
        if seq_force_screen_content_tools > 0 && !br.read_bit()? {
            // seq_choose_integer_mv == 0 -> seq_force_integer_mv
            br.skip_bits(1)?;
        }
        if enable_order_hint {
            br.skip_bits(3)?; // order_hint_bits_minus_1
        }
    }
    // enable_superres(1) + enable_cdef(1) + enable_restoration(1)
    br.skip_bits(3)?;

    // color_config() (§5.5.2)
    let high_bitdepth = br.read_bit()?;
    let twelve_bit = if seq_profile == 2 && high_bitdepth {
        br.read_bit()?
    } else {
        false
    };
    let monochrome = if seq_profile == 1 {
        false
    } else {
        br.read_bit()?
    };
    let (color_primaries, transfer_characteristics, matrix_coefficients) = if br.read_bit()? {
        (
            br.read_bits(8)? as u8,
            br.read_bits(8)? as u8,
            br.read_bits(8)? as u8,
        )
    } else {
        (2, 2, 2)
    };

    let (chroma_subsampling_x, chroma_subsampling_y, chroma_sample_position) = if monochrome {
        br.skip_bits(1)?; // color_range
        (true, true, 0u8)
    } else if color_primaries == 1 && transfer_characteristics == 13 && matrix_coefficients == 0 {
        (false, false, 0u8)
    } else {
        br.skip_bits(1)?; // color_range
        let (sub_x, sub_y) = match seq_profile {
            0 => (true, true),
            1 => (false, false),
            _ if twelve_bit => {
                let sx = br.read_bit()?;
                let sy = if sx { br.read_bit()? } else { false };
                (sx, sy)
            }
            _ => (true, false),
        };
        let csp = if sub_x && sub_y {
            br.read_bits(2)? as u8
        } else {
            0u8
        };
        (sub_x, sub_y, csp)
    };
    if !monochrome {
        br.skip_bits(1)?; // separate_uv_delta_q
    }
    br.skip_bits(1)?; // film_grain_params_present

    Some(ParsedSeqHeader {
        seq_profile,
        seq_level_idx_0,
        seq_tier_0,
        high_bitdepth,
        twelve_bit,
        monochrome,
        chroma_subsampling_x,
        chroma_subsampling_y,
        chroma_sample_position,
    })
}

/// Extracts the Sequence Header OBU from an AV1 OBU stream and encodes a standard 4-byte + OBU
/// `av1C` box payload for CoreMedia (`kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms`).
pub fn extract_av1c_config(obu_stream: &[u8]) -> Option<Av1ConfigRecord> {
    let mut offset = 0usize;
    while offset < obu_stream.len() {
        let header = obu_stream[offset];
        // Forbidden bit (bit 7) must be zero.
        if header & 0x80 != 0 {
            return None;
        }
        let obu_type = (header >> 3) & 0x0F;
        let has_extension = (header & 0x04) != 0;
        let has_size = (header & 0x02) != 0;
        let mut cursor = offset + 1;
        if has_extension {
            if cursor >= obu_stream.len() {
                return None;
            }
            cursor += 1;
        }
        let payload_len = if has_size {
            let (len, used) = read_leb128(&obu_stream[cursor..])?;
            cursor += used;
            len
        } else {
            obu_stream.len().checked_sub(cursor)?
        };
        let end = cursor.checked_add(payload_len)?;
        if end > obu_stream.len() {
            return None;
        }
        if obu_type == 1 {
            let parsed = parse_av1_sequence_header(&obu_stream[cursor..end])?;
            let mut bytes = Vec::with_capacity(4 + (end - offset));
            // marker=1 (1b) | version=1 (7b)
            bytes.push(0x81);
            // seq_profile(3b) | seq_level_idx_0(5b)
            bytes.push((parsed.seq_profile << 5) | (parsed.seq_level_idx_0 & 0x1F));
            // seq_tier_0(1b) | high_bitdepth(1b) | twelve_bit(1b) | monochrome(1b) |
            // chroma_subsampling_x(1b) | chroma_subsampling_y(1b) | chroma_sample_position(2b)
            bytes.push(
                ((parsed.seq_tier_0 & 1) << 7)
                    | (u8::from(parsed.high_bitdepth) << 6)
                    | (u8::from(parsed.twelve_bit) << 5)
                    | (u8::from(parsed.monochrome) << 4)
                    | (u8::from(parsed.chroma_subsampling_x) << 3)
                    | (u8::from(parsed.chroma_subsampling_y) << 2)
                    | (parsed.chroma_sample_position & 0x03),
            );
            // reserved(3b)=0 | initial_presentation_delay_present(1b)=0 | reserved(4b)=0
            bytes.push(0x00);
            // Exact Sequence Header OBU bytes as `configOBUs`.
            bytes.extend_from_slice(&obu_stream[offset..end]);
            return Some(Av1ConfigRecord {
                seq_profile: parsed.seq_profile,
                seq_level_idx_0: parsed.seq_level_idx_0,
                seq_tier_0: parsed.seq_tier_0,
                high_bitdepth: parsed.high_bitdepth,
                twelve_bit: parsed.twelve_bit,
                monochrome: parsed.monochrome,
                chroma_subsampling_x: parsed.chroma_subsampling_x,
                chroma_subsampling_y: parsed.chroma_subsampling_y,
                chroma_sample_position: parsed.chroma_sample_position,
                bytes,
            });
        }
        offset = end;
    }
    None
}


#[cfg(test)]
mod tests {
use super::*;
#[derive(Default)]
struct BitWriter {
    bytes: Vec<u8>,
    bit_pos: usize,
}

impl BitWriter {
    fn write_bits(&mut self, value: u32, count: usize) {
        for i in (0..count).rev() {
            let bit = ((value >> i) & 1) as u8;
            if self.bit_pos.is_multiple_of(8) {
                self.bytes.push(0);
            }
            let shift = 7 - (self.bit_pos % 8);
            *self.bytes.last_mut().unwrap() |= bit << shift;
            self.bit_pos += 1;
        }
    }

    fn write_bool(&mut self, value: bool) {
        self.write_bits(u32::from(value), 1);
    }

    fn finish_obu(mut self) -> Vec<u8> {
        // AV1 trailing_bits(): one '1' bit followed by zero-padding to byte boundary.
        self.write_bool(true);
        let payload = self.bytes;
        assert!(payload.len() < 128);
        let mut obu = vec![0x12, 0x00, 0x0A, payload.len() as u8];
        obu.extend_from_slice(&payload);
        obu
    }
}

#[test]
fn av1_obu_extracts_sequence_header_into_av1c_record() {
    // 1. Live (reduced_still=0) 10-bit 4:2:0 HDR10 Main Profile (seq_profile=0, level=5.1, tier=0).
    let mut hdr10 = BitWriter::default();
    hdr10.write_bits(0, 3); // seq_profile = 0 (Main)
    hdr10.write_bool(false); // still_picture
    hdr10.write_bool(false); // reduced_still_picture_header
    hdr10.write_bool(true); // timing_info_present_flag
    hdr10.write_bits(1001, 32); // num_units_in_display_tick
    hdr10.write_bits(120_000, 32); // time_scale
    hdr10.write_bool(true); // equal_picture_interval
    hdr10.write_bits(0b1, 1); // num_ticks_per_picture_minus_1 = 0 (uvlc)
    hdr10.write_bool(false); // decoder_model_info_present_flag
    hdr10.write_bool(false); // initial_display_delay_present_flag
    hdr10.write_bits(0, 5); // operating_points_cnt_minus_1 = 0
    hdr10.write_bits(0, 12); // operating_point_idc[0]
    hdr10.write_bits(13, 5); // seq_level_idx[0] = 13 (Level 5.1)
    hdr10.write_bits(0, 1); // seq_tier[0] = 0 (Main)
    hdr10.write_bits(11, 4); // frame_width_bits_minus_1 = 11 (12 bits)
    hdr10.write_bits(11, 4); // frame_height_bits_minus_1 = 11 (12 bits)
    hdr10.write_bits(3839, 12); // max_frame_width_minus_1
    hdr10.write_bits(2159, 12); // max_frame_height_minus_1
    hdr10.write_bool(false); // frame_id_numbers_present_flag
    hdr10.write_bits(0, 3); // superblock, filter_intra, intra_edge
    hdr10.write_bits(0, 4); // interintra, masked, warped, dual_filter
    hdr10.write_bool(true); // enable_order_hint
    hdr10.write_bits(0, 2); // jnt_comp, ref_frame_mvs
    hdr10.write_bool(true); // seq_choose_screen_content_tools
    hdr10.write_bool(true); // seq_choose_integer_mv
    hdr10.write_bits(6, 3); // order_hint_bits_minus_1
    hdr10.write_bits(0, 3); // superres, cdef, restoration
    // color_config(): 10-bit HDR10 (BT.2020 / PQ / BT.2020 NCL, colocated chroma)
    hdr10.write_bool(true); // high_bitdepth = true
    hdr10.write_bool(false); // mono_chrome = false
    hdr10.write_bool(true); // color_description_present_flag
    hdr10.write_bits(9, 8); // CP_BT_2020
    hdr10.write_bits(16, 8); // TC_SMPTE_2084 (PQ)
    hdr10.write_bits(9, 8); // MC_BT_2020_NCL
    hdr10.write_bool(false); // color_range (studio)
    hdr10.write_bits(2, 2); // chroma_sample_position = CSP_COLOCATED
    hdr10.write_bool(false); // separate_uv_delta_q
    hdr10.write_bool(false); // film_grain_params_present
    let hdr10_obu = hdr10.finish_obu();
    let av1c_hdr10 =
        extract_av1c_config(&hdr10_obu).expect("live 10-bit 4:2:0 HDR10 Sequence Header");
    assert_eq!(av1c_hdr10.seq_profile, 0);
    assert_eq!(av1c_hdr10.seq_level_idx_0, 13);
    assert_eq!(av1c_hdr10.seq_tier_0, 0);
    assert!(
        av1c_hdr10.high_bitdepth,
        "Main profile 10-bit HDR10 must set high_bitdepth"
    );
    assert!(!av1c_hdr10.twelve_bit && !av1c_hdr10.monochrome);
    assert!(av1c_hdr10.chroma_subsampling_x && av1c_hdr10.chroma_subsampling_y);
    assert_eq!(av1c_hdr10.chroma_sample_position, 2);
    assert_eq!(&av1c_hdr10.bytes[..4], &[0x81, 0x0D, 0x4E, 0x00]);
    assert_eq!(&av1c_hdr10.bytes[4..], &hdr10_obu[2..]);

    // 2. Live (reduced_still=0) 8-bit 4:4:4 High Profile (seq_profile=1, level=4.1, tier=1).
    let mut yuv444_8 = BitWriter::default();
    yuv444_8.write_bits(1, 3); // seq_profile = 1 (High / 4:4:4)
    yuv444_8.write_bool(false); // still_picture
    yuv444_8.write_bool(false); // reduced_still_picture_header
    yuv444_8.write_bool(false); // timing_info_present_flag
    yuv444_8.write_bool(false); // initial_display_delay_present_flag
    yuv444_8.write_bits(0, 5); // operating_points_cnt_minus_1 = 0
    yuv444_8.write_bits(0, 12); // operating_point_idc[0]
    yuv444_8.write_bits(9, 5); // seq_level_idx[0] = 9 (Level 4.1)
    yuv444_8.write_bits(1, 1); // seq_tier[0] = 1 (High)
    yuv444_8.write_bits(10, 4); // frame_width_bits_minus_1 = 10 (11 bits)
    yuv444_8.write_bits(10, 4); // frame_height_bits_minus_1 = 10 (11 bits)
    yuv444_8.write_bits(1919, 11);
    yuv444_8.write_bits(1079, 11);
    yuv444_8.write_bool(false); // frame_id_numbers_present_flag
    yuv444_8.write_bits(0, 3); // superblock, filter_intra, intra_edge
    yuv444_8.write_bits(0, 4); // interintra, masked, warped, dual_filter
    yuv444_8.write_bool(false); // enable_order_hint
    yuv444_8.write_bool(false); // seq_choose_screen_content_tools = 0
    yuv444_8.write_bits(0, 1); // seq_force_screen_content_tools = 0
    yuv444_8.write_bits(0, 3); // superres, cdef, restoration
    // color_config(): 8-bit 4:4:4 (seq_profile == 1 omits mono_chrome bit)
    yuv444_8.write_bool(false); // high_bitdepth = false
    yuv444_8.write_bool(false); // color_description_present_flag
    yuv444_8.write_bool(true); // color_range (full)
    yuv444_8.write_bool(false); // separate_uv_delta_q
    yuv444_8.write_bool(false); // film_grain_params_present
    let yuv444_obu = yuv444_8.finish_obu();
    let av1c_444 = extract_av1c_config(&yuv444_obu).expect("live 8-bit 4:4:4 Sequence Header");
    assert_eq!(av1c_444.seq_profile, 1);
    assert_eq!(av1c_444.seq_level_idx_0, 9);
    assert_eq!(av1c_444.seq_tier_0, 1);
    assert!(
        !av1c_444.high_bitdepth,
        "High profile 8-bit 4:4:4 must NOT set high_bitdepth"
    );
    assert!(!av1c_444.chroma_subsampling_x && !av1c_444.chroma_subsampling_y);
    assert_eq!(av1c_444.chroma_sample_position, 0);
    assert_eq!(&av1c_444.bytes[..4], &[0x81, 0x29, 0x80, 0x00]);
    assert_eq!(&av1c_444.bytes[4..], &yuv444_obu[2..]);

    // 3. Reduced-still (reduced_still=1) 10-bit 4:4:4 High Profile.
    let mut still = BitWriter::default();
    still.write_bits(1, 3); // seq_profile = 1
    still.write_bool(true); // still_picture
    still.write_bool(true); // reduced_still_picture_header
    still.write_bits(13, 5); // seq_level_idx[0] = 13
    still.write_bits(7, 4); // width bits = 8
    still.write_bits(7, 4); // height bits = 8
    still.write_bits(255, 8);
    still.write_bits(255, 8);
    still.write_bits(0, 3); // superblock, filter_intra, intra_edge
    still.write_bits(0, 3); // superres, cdef, restoration
    still.write_bool(true); // high_bitdepth = true
    still.write_bool(false); // color_description_present_flag
    still.write_bool(true); // color_range
    still.write_bool(false); // separate_uv_delta_q
    still.write_bool(false); // film_grain_params_present
    let still_obu = still.finish_obu();
    let av1c_still = extract_av1c_config(&still_obu).expect("reduced-still Sequence Header");
    assert_eq!(av1c_still.seq_profile, 1);
    assert_eq!(av1c_still.seq_level_idx_0, 13);
    assert_eq!(av1c_still.seq_tier_0, 0);
    assert!(av1c_still.high_bitdepth);
    assert!(!av1c_still.chroma_subsampling_x && !av1c_still.chroma_subsampling_y);

    // Corrupt forbidden bit and truncated Sequence Header OBU must fail cleanly.
    assert!(extract_av1c_config(&[0x8A, 0x04, 0, 0, 0, 0]).is_none());
    assert!(extract_av1c_config(&[0x0A, 0x02, 0x00, 0x00]).is_none());
}


}
