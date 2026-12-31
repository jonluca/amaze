/// Open-cell masks in MazeRouteState order. Each hexadecimal group is one row,
/// rightmost group first. Bit 0 is the left edge. Only solve the requested size.
enum MazeFallbackCatalog {
    private static func layouts(_ size: Int, _ masks: [SIMD4<UInt64>]) -> [MazeLayout] {
        masks.map { mask in
            let cells = MazeRouteState.cells(in: mask)
            let graph = MazeSlideGraph(open: mask)
            guard let start = cells.min(),
                  let route = MazeRoutePlanner.route(graph: graph, start: start, size: size)
            else { preconditionFailure("Unplayable fallback maze") }
            return MazeLayout(cells: cells, start: start, route: route, topology: MazeTopology(graph: graph, start: start))
        }
    }

    private static let size5 = layouts(5, [
        SIMD4(0x0011_001f_0009_000f, 0x0000_0000_0000_001d, 0, 0),
    ])
    private static let size6 = layouts(6, [
        SIMD4(0x003a_0032_003e_001f, 0x0000_0000_003d_0027, 0, 0),
        SIMD4(0x0035_001d_003b_002e, 0x0000_0000_0020_0020, 0, 0),
        SIMD4(0x0027_003f_003d_0003, 0x0000_0000_001b_002e, 0, 0),
    ])
    private static let size7 = layouts(7, [
        SIMD4(0x0076_005e_0013_007f, 0x0000_0007_0063_0077, 0, 0),
        SIMD4(0x007f_007d_003f_002f, 0x0000_0031_005f_0079, 0, 0),
        SIMD4(0x000f_005e_007a_0072, 0x0000_007d_007f_004f, 0, 0),
    ])
    private static let size8 = layouts(8, [
        SIMD4(0x00a9_00f9_00bf_00f7, 0x00d7_00df_00ed_0089, 0, 0),
        SIMD4(0x00be_00e7_00e4_00dc, 0x00df_00bb_00b6_00b6, 0, 0),
        SIMD4(0x00fd_00df_0016_00fe, 0x00f3_00be_0077_0073, 0, 0),
    ])
    private static let size9 = layouts(9, [
        SIMD4(0x007d_01bf_01fa_017e, 0x01ec_014c_01cd_007f, 0x0000_0000_0000_012f, 0),
        SIMD4(0x01ff_00fe_00cf_01dd, 0x01e8_01fb_015f_00f5, 0x0000_0000_0000_00f0, 0),
        SIMD4(0x01ee_013d_01a7_00fe, 0x01b9_01df_017b_016e, 0x0000_0000_0000_00cc, 0),
    ])
    private static let size10 = layouts(10, [
        SIMD4(0x01f7_03d4_0340_03c0, 0x01db_03bf_037a_03fe, 0x0000_0000_023f_033f, 0),
        SIMD4(0x011f_03e3_0322_02fe, 0x025f_025b_03df_037e, 0x0000_0000_02fb_0399, 0),
        SIMD4(0x03b4_00df_0045_00c7, 0x01fe_00af_01fa_01bb, 0x0000_0000_03af_03f7, 0),
    ])
    private static let size11 = layouts(11, [
        SIMD4(0x03f8_075f_065c_0676, 0x0265_07f5_074c_07ef, 0x0000_079f_06f1_023f, 0),
        SIMD4(0x033a_061e_061f_07b7, 0x07bf_03b5_07fc_05fa, 0x0000_03be_07d6_06fe, 0),
        SIMD4(0x07d7_047f_0407_07de, 0x036f_074f_07f1_06ff, 0x0000_06df_0778_0328, 0),
    ])
    private static let size12 = layouts(12, [
        SIMD4(0x0e77_0e3c_0fcf_0a3b, 0x09f7_0bbf_0ff9_077f, 0x01b8_0ff4_0934_0fe4, 0),
        SIMD4(0x0ba9_0f39_07f1_0c3f, 0x03bc_0798_07d8_0dfc, 0x0b9f_0dd4_06d4_037c, 0),
        SIMD4(0x06fe_0f9b_05f3_05bb, 0x0b88_0b8e_0fff_07fc, 0x0ffe_0f13_03f1_0f8e, 0),
    ])
    private static let size13 = layouts(13, [
        SIMD4(0x0ece_1ef3_07e1_1c77, 0x0ff3_0eff_0eff_0e3d, 0x1ffe_1c78_09f8_1f7c, 0x0000_0000_0000_0c5f),
        SIMD4(0x1ca9_04ae_1622_1eee, 0x0c7f_08ff_1fb9_18a9, 0x1f6f_1f3c_1f37_1dd5, 0x0000_0000_0000_1606),
        SIMD4(0x00bf_01e8_00de_006e, 0x0f79_07f8_1f9f_11ff, 0x1927_19a3_0cfe_04e7, 0x0000_0000_0000_1ffd),
    ])
    private static let size14 = layouts(14, [
        SIMD4(0x1efe_328e_2fff_3ffb, 0x2fcd_1f4d_09bf_0a27, 0x3a95_3e97_2a98_2aed, 0x0000_0000_07ff_1f95),
        SIMD4(0x04bd_04bb_07fb_0fae, 0x1193_1191_3997_0ffe, 0x3af7_2f16_33d6_1ffe, 0x0000_0000_1bf3_307d),
        SIMD4(0x21fe_3ff8_2348_3bd8, 0x3dc0_2577_3ddd_211c, 0x2393_1fd3_3bd3_0fff, 0x0000_0000_3efa_23f3),
    ])
    private static let size15 = layouts(15, [
        SIMD4(0x6ffd_7fff_53c7_5e83, 0x7ffb_6f50_7df1_2b91, 0x418f_4ef9_7ad9_3f7f, 0x0000_60ed_41cd_414d),
        SIMD4(0x42dc_7780_14c0_7740, 0x4574_7f07_477f_43fc, 0x6784_3c87_7cd0_5f54, 0x0000_7bfe_7ff7_7df5),
        SIMD4(0x1c59_2b39_3f7f_7def, 0x7e10_7f73_67fd_2fd9, 0x77fb_7f06_6ff7_6b1d, 0x0000_7fde_33ff_3f9b),
    ])
    private static let size16 = layouts(16, [
        SIMD4(0x39d6_bb82_bbb2_fbee, 0x32fd_3385_3ff7_37df, 0xaf8d_beed_93df_f254, 0xe6ef_9df9_9b8d_bf0c),
        SIMD4(0x1fcb_fe7b_0fc1_04f7, 0xdffe_ff7f_ed0b_350b, 0x376b_388e_4f81_798f, 0xfec0_1ee0_fdbf_b571),
        SIMD4(0x0d87_effc_ada5_ffbf, 0xfdfc_fd4e_7fce_3dbb, 0x2b5f_ba7e_8bf8_bf96, 0x381f_fff8_203d_3827),
    ])

    static func layouts(size: Int) -> [MazeLayout] {
        switch size {
        case 5: size5
        case 6: size6
        case 7: size7
        case 8: size8
        case 9: size9
        case 10: size10
        case 11: size11
        case 12: size12
        case 13: size13
        case 14: size14
        case 15: size15
        case 16: size16
        default: preconditionFailure("Maze size must be between 5 and 16")
        }
    }
}
