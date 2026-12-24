#ifndef ZIP_ARCHIVE_READER_H
#define ZIP_ARCHIVE_READER_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    char name[512];
    uint16_t method;
    uint32_t compressed_size;
    uint32_t uncompressed_size;
    uint32_t local_header_offset;
    bool is_directory;
} zip_entry_info_t;

int zip_list_entries(
    const char *zip_path,
    zip_entry_info_t *out_entries,
    int max_entries
);

int64_t zip_extract_entry_to_memory(
    const char *zip_path,
    const zip_entry_info_t *entry,
    uint8_t *out_buf,
    size_t max_bytes
);

bool zip_extract_entry_to_file(
    const char *zip_path,
    const zip_entry_info_t *entry,
    const char *dest_path
);

#ifdef __cplusplus
}
#endif

#endif /* ZIP_ARCHIVE_READER_H */
