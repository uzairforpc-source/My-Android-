#include "erofs_parser.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/stat.h>

#define EROFS_ISLOTBITS 5
#define EROFS_INODE_LAYOUT_COMPACT 0
#define EROFS_INODE_LAYOUT_EXTENDED 1

#define EROFS_INODE_FLAT_PLAIN 0
#define EROFS_INODE_COMPRESSED_FULL 1
#define EROFS_INODE_FLAT_INLINE 2
#define EROFS_INODE_COMPRESSED_COMPACT 3
#define EROFS_INODE_CHUNK_BASED 4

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
    if (!image_path || !out_info) return false;
    memset(out_info, 0, sizeof(erofs_super_info_t));

    FILE *fp = fopen(image_path, "rb");
    if (!fp) return false;

    uint8_t sb[128];
    if (fseek(fp, EROFS_SUPER_OFFSET, SEEK_SET) != 0) {
        fclose(fp);
        return false;
    }

    size_t nread = fread(sb, 1, sizeof(sb), fp);
    fclose(fp);
    if (nread < 96) return false;

    uint32_t magic = read_le32(sb + 0);
    out_info->magic = magic;
    if (magic != EROFS_SUPER_MAGIC_V1) return false;

    out_info->valid = true;
    out_info->checksum = read_le32(sb + 4);
    out_info->feature_compat = read_le32(sb + 8);
    uint8_t blkszbits = sb[12];
    out_info->block_size = (blkszbits >= 9 && blkszbits <= 20) ? (1u << blkszbits) : 4096u;
    out_info->root_nid = read_le16(sb + 14);
    out_info->inodes = read_le64(sb + 16);
    out_info->build_time = read_le64(sb + 24);
    out_info->blocks = read_le32(sb + 36);
    out_info->meta_blkaddr = read_le32(sb + 40);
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

static uint64_t nid_to_offset(const erofs_super_info_t *sb, uint64_t nid) {
    return ((uint64_t)sb->meta_blkaddr * (uint64_t)sb->block_size) + (nid << EROFS_ISLOTBITS);
}

static bool read_inode(FILE *fp, const erofs_super_info_t *sb, uint64_t nid, erofs_inode_info_t *out, uint64_t *out_inline_off) {
    uint64_t offset = nid_to_offset(sb, nid);
    if (fseeko(fp, (off_t)offset, SEEK_SET) != 0) return false;

    uint8_t buf[64];
    if (fread(buf, 1, 32, fp) != 32) return false;

    uint16_t format = read_le16(buf + 0);
    uint8_t layout = (uint8_t)(format & 0x01);
    uint8_t data_layout = (uint8_t)((format >> 1) & 0x07);

    memset(out, 0, sizeof(erofs_inode_info_t));
    out->nid = nid;
    out->data_layout = data_layout;
    out->is_compressed = (data_layout == EROFS_INODE_COMPRESSED_FULL || data_layout == EROFS_INODE_COMPRESSED_COMPACT);

    if (layout == EROFS_INODE_LAYOUT_COMPACT) {
        out->mode = read_le16(buf + 4);
        out->size = (uint64_t)read_le32(buf + 8);
        out->raw_blkaddr = read_le32(buf + 16);
        *out_inline_off = offset + 32;
    } else {
        if (fread(buf + 32, 1, 32, fp) != 32) return false;
        out->mode = read_le16(buf + 4);
        out->size = read_le64(buf + 8);
        out->raw_blkaddr = read_le32(buf + 24);
        *out_inline_off = offset + 64;
    }

    uint16_t ftype = out->mode & 0xF000;
    out->is_dir = (ftype == 0x4000);
    out->is_symlink = (ftype == 0xA000);
    return true;
}

static bool read_plain_or_inline_block(
    FILE *fp,
    const erofs_super_info_t *sb,
    const erofs_inode_info_t *inode,
    uint64_t inline_off,
    uint64_t file_offset,
    uint8_t *dst,
    size_t len
) {
    if (file_offset >= inode->size) return false;
    size_t avail = (size_t)((inode->size - file_offset) < len ? (inode->size - file_offset) : len);

    if (inode->data_layout == EROFS_INODE_FLAT_PLAIN) {
        uint64_t disk_off = ((uint64_t)inode->raw_blkaddr * sb->block_size) + file_offset;
        if (fseeko(fp, (off_t)disk_off, SEEK_SET) != 0) return false;
        return fread(dst, 1, avail, fp) == avail;
    }

    if (inode->data_layout == EROFS_INODE_FLAT_INLINE) {
        uint64_t tail_size = inode->size % sb->block_size;
        uint64_t full_bytes = inode->size - tail_size;
        if (file_offset < full_bytes) {
            uint64_t chunk = full_bytes - file_offset;
            size_t first = chunk < avail ? (size_t)chunk : avail;
            uint64_t disk_off = ((uint64_t)inode->raw_blkaddr * sb->block_size) + file_offset;
            if (fseeko(fp, (off_t)disk_off, SEEK_SET) != 0) return false;
            if (fread(dst, 1, first, fp) != first) return false;
            if (first == avail) return true;
            if (fseeko(fp, (off_t)inline_off, SEEK_SET) != 0) return false;
            return fread(dst + first, 1, avail - first, fp) == (avail - first);
        } else {
            uint64_t tail_off = file_offset - full_bytes;
            if (fseeko(fp, (off_t)(inline_off + tail_off), SEEK_SET) != 0) return false;
            return fread(dst, 1, avail, fp) == avail;
        }
    }

    return false;
}

static int read_dir_entries_from_inode(
    FILE *fp,
    const erofs_super_info_t *sb,
    uint64_t dir_nid,
    erofs_dir_entry_t *entries,
    int max_entries
) {
    erofs_inode_info_t dir_inode;
    uint64_t inline_off = 0;
    if (!read_inode(fp, sb, dir_nid, &dir_inode, &inline_off)) return -1;
    if (!dir_inode.is_dir || dir_inode.is_compressed) return 0;

    uint8_t *blk = (uint8_t *)malloc(sb->block_size);
    if (!blk) return -1;

    int count = 0;
    uint64_t offset = 0;

    while (offset < dir_inode.size && count < max_entries) {
        size_t chunk = (size_t)((dir_inode.size - offset) < sb->block_size ? (dir_inode.size - offset) : sb->block_size);
        memset(blk, 0, sb->block_size);
        if (!read_plain_or_inline_block(fp, sb, &dir_inode, inline_off, offset, blk, chunk)) {
            break;
        }

        if (chunk < 12) break;
        uint16_t first_nameoff = read_le16(blk + 8);
        if (first_nameoff < 12 || first_nameoff > chunk) break;
        int n_dirents = first_nameoff / 12;

        for (int i = 0; i < n_dirents && count < max_entries; i++) {
            const uint8_t *de = blk + (i * 12);
            uint64_t child_nid = read_le64(de + 0);
            uint16_t nameoff = read_le16(de + 8);
            uint8_t ftype = de[10];

            uint16_t next_off = (i + 1 < n_dirents) ? read_le16(blk + ((i + 1) * 12) + 8) : (uint16_t)chunk;
            if (nameoff >= chunk || next_off < nameoff || next_off > chunk) continue;

            size_t name_len = next_off - nameoff;
            if (name_len == 0) continue;
            if (name_len > 255) name_len = 255;

            char name_buf[256];
            memcpy(name_buf, blk + nameoff, name_len);
            name_buf[name_len] = '\0';
            // Trim trailing NUL padding inside dirent name slot
            size_t actual_len = strnlen(name_buf, name_len);
            name_buf[actual_len] = '\0';

            if (strcmp(name_buf, ".") == 0 || strcmp(name_buf, "..") == 0 || actual_len == 0) {
                continue;
            }

            erofs_inode_info_t child_inode;
            uint64_t child_inline = 0;
            uint64_t child_size = 0;
            if (read_inode(fp, sb, child_nid, &child_inode, &child_inline)) {
                child_size = child_inode.size;
                if (ftype == EROFS_FT_UNKNOWN) {
                    if (child_inode.is_dir) ftype = EROFS_FT_DIR;
                    else if (child_inode.is_symlink) ftype = EROFS_FT_SYMLINK;
                    else ftype = EROFS_FT_REG_FILE;
                }
            }

            entries[count].nid = child_nid;
            entries[count].file_type = ftype;
            entries[count].size = child_size;
            strncpy(entries[count].name, name_buf, 255);
            entries[count].name[255] = '\0';
            count++;
        }

        offset += sb->block_size;
    }

    free(blk);
    return count;
}

static bool resolve_nid_internal(
    FILE *fp,
    const erofs_super_info_t *sb,
    const char *vfs_path,
    uint64_t *out_nid
) {
    uint64_t curr = sb->root_nid;
    if (!vfs_path || strcmp(vfs_path, "/") == 0 || strlen(vfs_path) == 0) {
        *out_nid = curr;
        return true;
    }

    char copy_path[1024];
    strncpy(copy_path, vfs_path, sizeof(copy_path) - 1);
    copy_path[sizeof(copy_path) - 1] = '\0';

    erofs_dir_entry_t *tmp = (erofs_dir_entry_t *)calloc(512, sizeof(erofs_dir_entry_t));
    if (!tmp) return false;

    char *saveptr = NULL;
    char *token = strtok_r(copy_path, "/", &saveptr);
    bool ok = true;

    while (token != NULL) {
        int n = read_dir_entries_from_inode(fp, sb, curr, tmp, 512);
        if (n <= 0) {
            ok = false;
            break;
        }
        bool found = false;
        for (int i = 0; i < n; i++) {
            if (strcmp(tmp[i].name, token) == 0) {
                curr = tmp[i].nid;
                found = true;
                break;
            }
        }
        if (!found) {
            ok = false;
            break;
        }
        token = strtok_r(NULL, "/", &saveptr);
    }

    free(tmp);
    if (ok) *out_nid = curr;
    return ok;
}

bool erofs_resolve_path(const char *image_path, const char *vfs_path, erofs_inode_info_t *out_inode) {
    if (!image_path || !out_inode) return false;
    erofs_super_info_t sb;
    if (!erofs_parse_superblock(image_path, &sb)) return false;

    FILE *fp = fopen(image_path, "rb");
    if (!fp) return false;

    uint64_t nid = 0;
    bool ok = resolve_nid_internal(fp, &sb, vfs_path, &nid);
    if (ok) {
        uint64_t inline_off = 0;
        ok = read_inode(fp, &sb, nid, out_inode, &inline_off);
    }
    fclose(fp);
    return ok;
}

int erofs_list_directory(
    const char *image_path,
    const char *vfs_path,
    erofs_dir_entry_t *entries,
    int max_entries
) {
    if (!image_path || !entries || max_entries <= 0) return -1;
    erofs_super_info_t sb;
    if (!erofs_parse_superblock(image_path, &sb)) return -1;

    FILE *fp = fopen(image_path, "rb");
    if (!fp) return -1;

    uint64_t nid = 0;
    int result = -1;
    if (resolve_nid_internal(fp, &sb, vfs_path, &nid)) {
        result = read_dir_entries_from_inode(fp, &sb, nid, entries, max_entries);
    }
    fclose(fp);
    return result;
}

int64_t erofs_read_file_bytes(
    const char *image_path,
    const char *vfs_path,
    uint8_t *out_buf,
    size_t max_bytes
) {
    if (!image_path || !vfs_path || !out_buf || max_bytes == 0) return -1;
    erofs_super_info_t sb;
    if (!erofs_parse_superblock(image_path, &sb)) return -1;

    FILE *fp = fopen(image_path, "rb");
    if (!fp) return -1;

    uint64_t nid = 0;
    if (!resolve_nid_internal(fp, &sb, vfs_path, &nid)) {
        fclose(fp);
        return -1;
    }

    erofs_inode_info_t inode;
    uint64_t inline_off = 0;
    if (!read_inode(fp, &sb, nid, &inode, &inline_off) || inode.is_dir || inode.is_compressed) {
        fclose(fp);
        return -1;
    }

    size_t to_read = inode.size < max_bytes ? (size_t)inode.size : max_bytes;
    bool ok = read_plain_or_inline_block(fp, &sb, &inode, inline_off, 0, out_buf, to_read);
    fclose(fp);
    return ok ? (int64_t)to_read : -1;
}
