#include "erofs_parser.h"
#include <stdio.h>
#include <string.h>

static uint16_t read_le16(const uint8_t *buf) {
    return (uint16_t)buf[0] | ((uint16_t)buf[1] << 8);
}

static uint32_t read_le32(const uint8_t *buf) {
    return (uint32_t)buf[0] |
           ((uint32_t)buf[1] << 8) |
           ((uint32_t)buf[2] << 16) |
           ((uint32_t)buf[3] << 24);
}

static uint64_t read_le64(const uint8_t *buf) {
    return (uint64_t)read_le32(buf) | ((uint64_t)read_le32(buf + 4) << 32);
}

bool erofs_parse_superblock(const char *image_path, erofs_super_info_t *out_info) {
    if (!image_path || !out_info) {
        return false;
    }

    memset(out_info, 0, sizeof(erofs_super_info_t));

    FILE *fp = fopen(image_path, "rb");
    if (!fp) {
        return false;
    }

    uint8_t sb[128];
    if (fseek(fp, EROFS_SUPER_OFFSET, SEEK_SET) != 0) {
        fclose(fp);
        return false;
    }

    size_t nread = fread(sb, 1, sizeof(sb), fp);
    fclose(fp);

    if (nread < 96) {
        return false;
    }

    uint32_t magic = read_le32(sb + 0);
    out_info->magic = magic;
    if (magic != EROFS_SUPER_MAGIC_V1) {
        return false;
    }

    out_info->valid = true;
    out_info->checksum = read_le32(sb + 4);
    out_info->feature_compat = read_le32(sb + 8);
    uint8_t blkszbits = sb[12];
    out_info->block_size = (blkszbits >= 9 && blkszbits <= 20) ? (1u << blkszbits) : 4096u;
    out_info->root_nid = read_le16(sb + 14);
    out_info->inodes = read_le64(sb + 16);
    out_info->build_time = read_le64(sb + 24);
    out_info->blocks = read_le32(sb + 36);
    out_info->feature_incompat = read_le32(sb + 80);

    memcpy(out_info->volume_name, sb + 64, 16);
    out_info->volume_name[16] = '\0';

    snprintf(
        out_info->uuid_hex,
        sizeof(out_info->uuid_hex),
        "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
        sb[48], sb[49], sb[50], sb[51],
        sb[52], sb[53], sb[54], sb[55],
        sb[56], sb[57], sb[58], sb[59],
        sb[60], sb[61], sb[62], sb[63]
    );

    return true;
}
