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

#define EROFS_FT_UNKNOWN 0
#define EROFS_FT_REG_FILE 1
#define EROFS_FT_DIR 2
#define EROFS_FT_CHRDEV 3
#define EROFS_FT_BLKDEV 4
#define EROFS_FT_FIFO 5
#define EROFS_FT_SOCK 6
#define EROFS_FT_SYMLINK 7

typedef struct {
    bool valid;
    uint32_t magic;
    uint32_t checksum;
    uint32_t feature_compat;
    uint32_t feature_incompat;
    uint32_t block_size;
    uint32_t blocks;
    uint32_t meta_blkaddr;
    uint64_t inodes;
    uint64_t build_time;
    uint16_t root_nid;
    char volume_name[17];
    char uuid_hex[37];
} erofs_super_info_t;

typedef struct {
    uint64_t nid;
    uint8_t file_type;
    uint64_t size;
    char name[256];
} erofs_dir_entry_t;

typedef struct {
    uint64_t nid;
    uint8_t data_layout;
    uint16_t mode;
    uint64_t size;
    uint32_t raw_blkaddr;
    bool is_dir;
    bool is_symlink;
    bool is_compressed;
} erofs_inode_info_t;

bool erofs_parse_superblock(const char *image_path, erofs_super_info_t *out_info);

bool erofs_resolve_path(
    const char *image_path,
    const char *vfs_path,
    erofs_inode_info_t *out_inode
);

int erofs_list_directory(
    const char *image_path,
    const char *vfs_path,
    erofs_dir_entry_t *entries,
    int max_entries
);

int64_t erofs_read_file_bytes(
    const char *image_path,
    const char *vfs_path,
    uint8_t *out_buf,
    size_t max_bytes
);

#ifdef __cplusplus
}
#endif

#endif /* EROFS_PARSER_H */
