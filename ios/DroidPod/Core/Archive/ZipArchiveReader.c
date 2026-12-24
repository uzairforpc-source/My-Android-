#include "ZipArchiveReader.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <zlib.h>

static uint16_t z_le16(const uint8_t *b) {
    return (uint16_t)b[0] | ((uint16_t)b[1] << 8);
}

static uint32_t z_le32(const uint8_t *b) {
    return (uint32_t)b[0] | ((uint32_t)b[1] << 8) | ((uint32_t)b[2] << 16) | ((uint32_t)b[3] << 24);
}

static bool find_eocd(FILE *fp, uint64_t file_size, uint32_t *cd_offset, uint16_t *total_entries) {
    if (file_size < 22) return false;
    size_t search_len = (size_t)(file_size < 65557 ? file_size : 65557);
    uint8_t *tail = (uint8_t *)malloc(search_len);
    if (!tail) return false;

    if (fseeko(fp, (off_t)(file_size - search_len), SEEK_SET) != 0 ||
        fread(tail, 1, search_len, fp) != search_len) {
        free(tail);
        return false;
    }

    bool found = false;
    for (ssize_t i = (ssize_t)search_len - 22; i >= 0; i--) {
        if (tail[i] == 0x50 && tail[i + 1] == 0x4b && tail[i + 2] == 0x05 && tail[i + 3] == 0x06) {
            *total_entries = z_le16(tail + i + 10);
            *cd_offset = z_le32(tail + i + 16);
            found = true;
            break;
        }
    }

    free(tail);
    return found;
}

int zip_list_entries(const char *zip_path, zip_entry_info_t *out_entries, int max_entries) {
    if (!zip_path || !out_entries || max_entries <= 0) return -1;
    FILE *fp = fopen(zip_path, "rb");
    if (!fp) return -1;

    if (fseeko(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        return -1;
    }
    off_t end_pos = ftello(fp);
    if (end_pos <= 0) {
        fclose(fp);
        return -1;
    }

    uint32_t cd_offset = 0;
    uint16_t total_entries = 0;
    if (!find_eocd(fp, (uint64_t)end_pos, &cd_offset, &total_entries)) {
        fclose(fp);
        return -1;
    }

    if (fseeko(fp, (off_t)cd_offset, SEEK_SET) != 0) {
        fclose(fp);
        return -1;
    }

    int count = 0;
    for (uint16_t i = 0; i < total_entries && count < max_entries; i++) {
        uint8_t hdr[46];
        if (fread(hdr, 1, 46, fp) != 46) break;
        if (z_le32(hdr) != 0x02014b50u) break;

        uint16_t method = z_le16(hdr + 10);
        uint32_t comp_size = z_le32(hdr + 20);
        uint32_t uncomp_size = z_le32(hdr + 24);
        uint16_t name_len = z_le16(hdr + 28);
        uint16_t extra_len = z_le16(hdr + 30);
        uint16_t comment_len = z_le16(hdr + 32);
        uint32_t local_off = z_le32(hdr + 42);

        size_t copy_len = name_len < 511 ? name_len : 511;
        if (copy_len > 0 && fread(out_entries[count].name, 1, copy_len, fp) != copy_len) break;
        out_entries[count].name[copy_len] = '\0';

        if (name_len > copy_len) {
            fseeko(fp, (off_t)(name_len - copy_len), SEEK_CUR);
        }
        if (extra_len + comment_len > 0) {
            fseeko(fp, (off_t)(extra_len + comment_len), SEEK_CUR);
        }

        out_entries[count].method = method;
        out_entries[count].compressed_size = comp_size;
        out_entries[count].uncompressed_size = uncomp_size;
        out_entries[count].local_header_offset = local_off;
        out_entries[count].is_directory = (copy_len > 0 && out_entries[count].name[copy_len - 1] == '/');
        count++;
    }

    fclose(fp);
    return count;
}

static bool seek_to_local_data(FILE *fp, uint32_t local_off) {
    if (fseeko(fp, (off_t)local_off, SEEK_SET) != 0) return false;
    uint8_t lhdr[30];
    if (fread(lhdr, 1, 30, fp) != 30) return false;
    if (z_le32(lhdr) != 0x04034b50u) return false;
    uint16_t name_len = z_le16(lhdr + 26);
    uint16_t extra_len = z_le16(lhdr + 28);
    return fseeko(fp, (off_t)(name_len + extra_len), SEEK_CUR) == 0;
}

int64_t zip_extract_entry_to_memory(
    const char *zip_path,
    const zip_entry_info_t *entry,
    uint8_t *out_buf,
    size_t max_bytes
) {
    if (!zip_path || !entry || !out_buf || entry->is_directory) return -1;
    if (entry->uncompressed_size > max_bytes) return -1;

    FILE *fp = fopen(zip_path, "rb");
    if (!fp) return -1;
    if (!seek_to_local_data(fp, entry->local_header_offset)) {
        fclose(fp);
        return -1;
    }

    if (entry->method == 0) {
        size_t n = fread(out_buf, 1, entry->uncompressed_size, fp);
        fclose(fp);
        return (n == entry->uncompressed_size) ? (int64_t)n : -1;
    }

    if (entry->method != 8) {
        fclose(fp);
        return -1;
    }

    uint8_t *comp = (uint8_t *)malloc(entry->compressed_size ? entry->compressed_size : 1);
    if (!comp) {
        fclose(fp);
        return -1;
    }
    if (fread(comp, 1, entry->compressed_size, fp) != entry->compressed_size) {
        free(comp);
        fclose(fp);
        return -1;
    }
    fclose(fp);

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = comp;
    strm.avail_in = entry->compressed_size;
    strm.next_out = out_buf;
    strm.avail_out = entry->uncompressed_size;

    if (inflateInit2(&strm, -MAX_WBITS) != Z_OK) {
        free(comp);
        return -1;
    }
    int rc = inflate(&strm, Z_FINISH);
    size_t produced = strm.total_out;
    inflateEnd(&strm);
    free(comp);

    if (rc != Z_STREAM_END && rc != Z_OK) return -1;
    return (int64_t)produced;
}

bool zip_extract_entry_to_file(
    const char *zip_path,
    const zip_entry_info_t *entry,
    const char *dest_path
) {
    if (!zip_path || !entry || !dest_path || entry->is_directory) return false;
    size_t sz = entry->uncompressed_size;
    uint8_t *buf = (uint8_t *)malloc(sz > 0 ? sz : 1);
    if (!buf) return false;

    bool ok = false;
    if (sz == 0 || zip_extract_entry_to_memory(zip_path, entry, buf, sz) == (int64_t)sz) {
        FILE *out = fopen(dest_path, "wb");
        if (out) {
            if (sz == 0 || fwrite(buf, 1, sz, out) == sz) {
                ok = true;
            }
            fclose(out);
        }
    }
    free(buf);
    return ok;
}
