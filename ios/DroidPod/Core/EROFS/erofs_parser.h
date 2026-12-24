#ifndef EROFS_PARSER_H
#define EROFS_PARSER_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define EROFS_SUPER_OFFSET 1024
#define EROFS_SUPER_MAGIC_V1 0xE0F5E1E2u

typedef struct {
    bool valid;
    uint32_t magic;
    uint32_t checksum;
    uint32_t feature_compat;
    uint32_t feature_incompat;
    uint32_t block_size;
    uint32_t blocks;
    uint64_t inodes;
    uint64_t build_time;
    uint16_t root_nid;
    char volume_name[17];
    char uuid_hex[37];
} erofs_super_info_t;

bool erofs_parse_superblock(const char *image_path, erofs_super_info_t *out_info);

#ifdef __cplusplus
}
#endif

#endif /* EROFS_PARSER_H */
