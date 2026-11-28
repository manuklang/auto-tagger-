#include "ctaglib.h"

#include <taglib/fileref.h>
#include <taglib/tfile.h>
#include <taglib/tpropertymap.h>
#include <taglib/tvariant.h>
#include <taglib/tstring.h>
#include <taglib/tstringlist.h>
#include <taglib/tbytevector.h>
#include <taglib/audioproperties.h>
#include <taglib/mpegfile.h>
#include <taglib/mp4file.h>
#include <taglib/id3v2tag.h>
#include <taglib/id3v2header.h>

#include <cstdlib>
#include <cstring>

struct ctl_handle {
    TagLib::FileRef ref;
    explicit ctl_handle(const char *path) : ref(path) {}
};

static char *dup_string(const TagLib::String &s) {
    std::string utf8 = s.to8Bit(true);
    char *out = static_cast<char *>(std::malloc(utf8.size() + 1));
    if (!out) return nullptr;
    std::memcpy(out, utf8.c_str(), utf8.size() + 1);
    return out;
}

ctl_handle *ctl_open(const char *path) {
    if (!path) return nullptr;
    ctl_handle *h = new ctl_handle(path);
    if (h->ref.isNull() || !h->ref.file() || !h->ref.file()->isValid()) {
        delete h;
        return nullptr;
    }
    return h;
}

int ctl_audio_length_ms(ctl_handle *handle) {
    if (!handle) return -1;
    TagLib::AudioProperties *p = handle->ref.audioProperties();
    return p ? p->lengthInMilliseconds() : -1;
}

void ctl_close(ctl_handle *handle) { delete handle; }

char *ctl_get(ctl_handle *handle, const char *key) {
    if (!handle || !key) return nullptr;
    TagLib::PropertyMap props = handle->ref.file()->properties();
    auto it = props.find(TagLib::String(key, TagLib::String::UTF8));
    if (it == props.end() || it->second.isEmpty()) return nullptr;
    return dup_string(it->second.front());
}

void ctl_set(ctl_handle *handle, const char *key, const char *value) {
    if (!handle || !key) return;
    TagLib::String k(key, TagLib::String::UTF8);
    TagLib::PropertyMap props = handle->ref.file()->properties();
    props.erase(k);
    if (value) {
        props.insert(k, TagLib::StringList(TagLib::String(value, TagLib::String::UTF8)));
    }
    handle->ref.file()->setProperties(props);
}

char **ctl_get_list(ctl_handle *handle, const char *key, size_t *count) {
    if (count) *count = 0;
    if (!handle || !key) return nullptr;
    TagLib::PropertyMap props = handle->ref.file()->properties();
    auto it = props.find(TagLib::String(key, TagLib::String::UTF8));
    if (it == props.end() || it->second.isEmpty()) return nullptr;
    size_t n = it->second.size();
    char **out = static_cast<char **>(std::calloc(n, sizeof(char *)));
    if (!out) return nullptr;
    size_t i = 0;
    for (const auto &value : it->second) {
        out[i] = dup_string(value);
        if (!out[i]) {
            for (size_t j = 0; j < i; j++) std::free(out[j]);
            std::free(out);
            return nullptr;
        }
        i++;
    }
    if (count) *count = n;
    return out;
}

void ctl_set_list(ctl_handle *handle, const char *key, const char *const *values, size_t count) {
    if (!handle || !key) return;
    TagLib::String k(key, TagLib::String::UTF8);
    TagLib::PropertyMap props = handle->ref.file()->properties();
    props.erase(k);
    if (values && count > 0) {
        TagLib::StringList list;
        for (size_t i = 0; i < count; i++) {
            if (values[i]) list.append(TagLib::String(values[i], TagLib::String::UTF8));
        }
        if (!list.isEmpty()) props.insert(k, list);
    }
    handle->ref.file()->setProperties(props);
}

static const TagLib::String kFrontCover("Front Cover");

static bool is_mp4(ctl_handle *handle) {
    return dynamic_cast<TagLib::MP4::File *>(handle->ref.file()) != nullptr;
}

static bool is_front_cover(const TagLib::VariantMap &pic, bool mp4) {
    // MP4 pictures carry no picture type, so there an untyped picture counts as the front cover.
    // Every other format must say "Front Cover" explicitly.
    TagLib::String type = pic.value("pictureType").toString();
    return type == kFrontCover || (mp4 && type.isEmpty());
}

static unsigned char *copy_picture(const TagLib::VariantMap &pic, size_t *len) {
    TagLib::ByteVector data = pic.value("data").toByteVector();
    if (data.isEmpty()) return nullptr;
    unsigned char *out = static_cast<unsigned char *>(std::malloc(data.size()));
    if (!out) return nullptr;
    std::memcpy(out, data.data(), data.size());
    if (len) *len = data.size();
    return out;
}

unsigned char *ctl_get_cover(ctl_handle *handle, size_t *len) {
    if (len) *len = 0;
    if (!handle) return nullptr;
    auto pictures = handle->ref.file()->complexProperties("PICTURE");
    if (pictures.isEmpty()) return nullptr;
    // Prefer the front cover; otherwise the first picture.
    bool mp4 = is_mp4(handle);
    for (const auto &pic : pictures) {
        if (is_front_cover(pic, mp4)) return copy_picture(pic, len);
    }
    return copy_picture(pictures.front(), len);
}

unsigned char *ctl_get_front_cover(ctl_handle *handle, size_t *len) {
    if (len) *len = 0;
    if (!handle) return nullptr;
    bool mp4 = is_mp4(handle);
    for (const auto &pic : handle->ref.file()->complexProperties("PICTURE")) {
        if (is_front_cover(pic, mp4)) return copy_picture(pic, len);
    }
    return nullptr;
}

static TagLib::VariantMap make_picture(const unsigned char *data, size_t len, const char *mime, const char *type) {
    TagLib::VariantMap pic;
    pic["data"] = TagLib::ByteVector(reinterpret_cast<const char *>(data), static_cast<unsigned int>(len));
    pic["mimeType"] = TagLib::String(mime ? mime : "image/jpeg");
    pic["pictureType"] = TagLib::String(type ? type : "Front Cover");
    pic["description"] = TagLib::String("");
    return pic;
}

void ctl_add_picture(ctl_handle *handle, const unsigned char *data, size_t len, const char *mime, const char *type) {
    if (!handle || !data || len == 0) return;
    auto pictures = handle->ref.file()->complexProperties("PICTURE");
    pictures.append(make_picture(data, len, mime, type));
    handle->ref.file()->setComplexProperties("PICTURE", pictures);
}

int ctl_picture_count(ctl_handle *handle, const char *type) {
    if (!handle || !type) return 0;
    TagLib::String t(type, TagLib::String::UTF8);
    int n = 0;
    bool mp4 = is_mp4(handle);
    for (const auto &pic : handle->ref.file()->complexProperties("PICTURE")) {
        if (t == kFrontCover ? is_front_cover(pic, mp4) : pic.value("pictureType").toString() == t) n++;
    }
    return n;
}

void ctl_set_cover(ctl_handle *handle, const unsigned char *data, size_t len, const char *mime) {
    if (!handle) return;
    // Keep every picture that is not the front cover; replace (or remove) only the front cover.
    TagLib::List<TagLib::VariantMap> pictures;
    bool mp4 = is_mp4(handle);
    for (const auto &pic : handle->ref.file()->complexProperties("PICTURE")) {
        if (!is_front_cover(pic, mp4)) pictures.append(pic);
    }
    if (data && len > 0) pictures.append(make_picture(data, len, mime, "Front Cover"));
    handle->ref.file()->setComplexProperties("PICTURE", pictures);
}

bool ctl_save(ctl_handle *handle) {
    if (!handle) return false;
    if (auto *mpeg = dynamic_cast<TagLib::MPEG::File *>(handle->ref.file())) {
        // Keep the file's tag layout: same ID3v2 major version (3 or 4; 4 if there was none),
        // no stripping of other tags, no copying v2 -> v1, and ID3v1 only if one already existed.
        TagLib::ID3v2::Version version = TagLib::ID3v2::v4;
        if (mpeg->hasID3v2Tag() && mpeg->ID3v2Tag()->header()->majorVersion() == 3) version = TagLib::ID3v2::v3;
        int tags = TagLib::MPEG::File::ID3v2;
        if (mpeg->hasID3v1Tag()) tags |= TagLib::MPEG::File::ID3v1;
        return mpeg->save(tags, TagLib::MPEG::File::StripNone, version, TagLib::MPEG::File::DoNotDuplicate);
    }
    return handle->ref.file()->save();
}
