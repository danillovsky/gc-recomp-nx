// hdpack: builds the larger-texture pack a port reads (textures.hdpack) from texture dumps.
//
// A dump (textures.dump, written by the runtime with "texture_dump = 1") holds the game's own
// textures as it decoded them, each with the state of the draw that showed it. This tool sorts
// them by use, enlarges them with the machine-learning scaler of macOS (VideoToolbox super
// resolution, 4x; 2x is that result halved), builds the smaller levels and compresses them.
//
// Every image keeps the game's texture as one of its levels: enlarged twice, level 2 is the
// original; levels below it are its reductions. Drawn at the size the game drew it, a surface
// shows the same texels as before. Only what the game enlarged on screen gains detail, and the
// enlarged levels are corrected so that reducing them gives the original back.
//
// Usage:
//   hdpack list DUMP...
//   hdpack sheet OUT.png [--class C] [--from N] [--count N] [--rules FILE] DUMP...
//   hdpack view KEY OUT.png [--rules FILE] [--cache DIR] DUMP...
//   hdpack build OUT.hdpack [--rules FILE] [--cache DIR] [--encoding bc|rgba] [--report FILE]
//                [--plain] DUMP...
// Rules file, one per line: "class NAME FACTOR" or "KEY FACTOR [note]"; FACTOR is 1 (leave the
// game's texture), 2 or 4. --plain enlarges with a smooth filter instead of the scaler.

#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <VideoToolbox/VideoToolbox.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

namespace {

using Bytes = std::vector<std::uint8_t>;

[[noreturn]] void fail(const std::string& message) {
    std::fprintf(stderr, "hdpack: %s\n", message.c_str());
    std::exit(1);
}
std::uint32_t get32(const std::uint8_t* p) { return p[0] | (p[1] << 8) | (p[2] << 16) | (std::uint32_t(p[3]) << 24); }
std::uint64_t get64(const std::uint8_t* p) { return get32(p) | (std::uint64_t(get32(p + 4)) << 32); }
void put16(Bytes& b, unsigned v) { b.push_back(std::uint8_t(v)); b.push_back(std::uint8_t(v >> 8)); }
void put32(Bytes& b, std::uint32_t v) { for (int i = 0; i < 4; ++i) b.push_back(std::uint8_t(v >> (8 * i))); }
void put64(Bytes& b, std::uint64_t v) { for (int i = 0; i < 8; ++i) b.push_back(std::uint8_t(v >> (8 * i))); }

// ---------------------------------------------------------------------------------------------
// Dumps and classes

struct Texture {
    std::uint64_t key = 0;
    int width = 0, height = 0;
    unsigned format = 0, levels = 0, wrap_s = 0, wrap_t = 0, min_filter = 0, magnify = 0;
    std::uint32_t projection = 0, blend = 0, alpha_test = 0, depth = 0, generation = 0;
    Bytes rgba;
    // Decided here.
    std::string kind, why;
    int factor = 1;
    bool opaque = true;
};

void read_dump(const std::string& path, std::map<std::uint64_t, Texture>& textures) {
    std::FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) fail("cannot read " + path);
    std::uint8_t head[52];
    std::size_t records = 0;
    while (std::fread(head, 1, sizeof head, f) == sizeof head && get32(head) == 0x44544347u) {
        const std::uint8_t* h = head + 8;
        Texture t;
        t.key = get64(h); t.width = h[8] | (h[9] << 8); t.height = h[10] | (h[11] << 8);
        t.format = h[12]; t.levels = h[13]; t.wrap_s = h[14]; t.wrap_t = h[15]; t.min_filter = h[16]; t.magnify = h[17];
        t.projection = get32(h + 20); t.blend = get32(h + 24); t.alpha_test = get32(h + 28); t.depth = get32(h + 32);
        t.generation = get32(h + 36);
        const std::uint32_t texels = get32(h + 40);
        if (get32(head + 4) != 44 + texels || texels != std::uint32_t(t.width) * t.height * 4) break;
        t.rgba.resize(texels);
        if (std::fread(t.rgba.data(), 1, texels, f) != texels) break;
        ++records;
        textures.emplace(t.key, std::move(t));
    }
    std::fclose(f);
    std::fprintf(stderr, "hdpack: %zu textures in %s\n", records, path.c_str());
}

struct Rules {
    std::map<std::string, int> kinds = {{"ui", 4}, {"world", 2}, {"cutout", 2}, {"distant", 2}, {"effect", 2}};
    std::map<std::uint64_t, std::pair<int, std::string>> keys;
};
Rules read_rules(const std::string& path) {
    Rules rules;
    if (path.empty()) return rules;
    std::FILE* f = std::fopen(path.c_str(), "r");
    if (!f) fail("cannot read " + path);
    char line[512];
    while (std::fgets(line, sizeof line, f)) {
        char a[64] = {}, b[64] = {}, note[256] = {};
        int factor = 0;
        if (line[0] == '#' || std::sscanf(line, "%63s", a) != 1) continue;
        if (!std::strcmp(a, "class")) {
            if (std::sscanf(line, "%*s %63s %d", b, &factor) != 2 || (factor != 1 && factor != 2 && factor != 4)) fail(std::string("bad rule: ") + line);
            rules.kinds[b] = factor;
            continue;
        }
        if (std::sscanf(line, "%*s %d %255[^\n]", &factor, note) < 1 || (factor != 1 && factor != 2 && factor != 4)) fail(std::string("bad rule: ") + line);
        rules.keys[std::strtoull(a, nullptr, 16)] = {factor, note};
    }
    std::fclose(f);
    return rules;
}

bool power_of_two(int v) { return v > 0 && !(v & (v - 1)); }

// The use a texture was seen in, from the registers of its draw, and the enlargement that use
// gets. The registers are those of one draw only, so this is a first sorting; the rules file
// names what the eye sorts better (faces, books, paintings and signs).
void classify(Texture& t, const Rules& rules) {
    const int w = t.width, h = t.height, longest = std::max(w, h);
    int lowest[4] = {255, 255, 255, 255}, highest[4] = {0, 0, 0, 0};
    for (std::size_t i = 0; i < t.rgba.size(); i += 4)
        for (int c = 0; c < 4; ++c) { lowest[c] = std::min<int>(lowest[c], t.rgba[i + c]); highest[c] = std::max<int>(highest[c], t.rgba[i + c]); }
    t.opaque = lowest[3] == 255;
    int range = 0;
    for (int c = 0; c < 4; ++c) range = std::max(range, highest[c] - lowest[c]);

    const bool orthographic = t.projection & 1;
    const bool blends = t.blend & 1;
    const unsigned destination = (t.blend >> 5) & 7;
    const unsigned compare0 = (t.alpha_test >> 16) & 7, compare1 = (t.alpha_test >> 19) & 7, logic = (t.alpha_test >> 22) & 3;
    const bool passes = (compare0 == 7 && compare1 == 7) || (logic == 1 && (compare0 == 7 || compare1 == 7));
    const bool depth_test = t.depth & 1, depth_write = t.depth & 0x10;
    const bool intensity = t.format <= 3;

    if (orthographic) t.kind = "ui";
    else if (blends && (destination == 1 || intensity)) t.kind = "effect";
    else if (!passes && !t.opaque) t.kind = "cutout";
    else if (!blends && !depth_write && !depth_test) t.kind = "distant";
    else t.kind = "world";

    const auto kind = rules.kinds.find(t.kind);
    t.factor = kind == rules.kinds.end() ? 2 : kind->second;
    t.why = t.kind;
    // "1x to 2x": the small ones stay. Large blended images are not particles: the game redraws
    // their texels itself (film, shadows).
    if (t.kind == "effect" && std::min(w, h) < 32) { t.factor = 1; t.why = "small effect"; }
    if (t.kind == "effect" && longest > 128) { t.factor = 1; t.why = "large effect"; }
    if (t.kind == "distant" && longest > 256) { t.factor = 1; t.why = "large distant"; }
    // Screen-filling pictures are drawn texel for pixel: nothing to gain.
    if (t.kind == "ui" && longest >= 512) { t.factor = 1; t.why = "screen-filling ui"; }
    const auto named = rules.keys.find(t.key);
    if (named != rules.keys.end()) { t.factor = named->second.first; t.why = named->second.second.empty() ? "rule" : named->second.second; }
    // What gains nothing, or is not a texture of the game's art.
    if (w < 8 || h < 8) { t.factor = 1; t.why = "tiny"; }
    else if (range < 6) { t.factor = 1; t.why = "flat"; }
    else if (longest > 512 || (longest >= 256 && (!power_of_two(w) || !power_of_two(h)))) { t.factor = 1; t.why = "screen-sized"; }
    while (t.factor > 1 && longest * t.factor > 1024) t.factor /= 2;
}

std::vector<Texture*> ordered(std::map<std::uint64_t, Texture>& textures) {
    std::vector<Texture*> list;
    for (auto& entry : textures) list.push_back(&entry.second);
    std::stable_sort(list.begin(), list.end(), [](const Texture* a, const Texture* b) {
        if (a->kind != b->kind) return a->kind < b->kind;
        if (a->width * a->height != b->width * b->height) return a->width * a->height > b->width * b->height;
        return a->key < b->key;
    });
    return list;
}

// ---------------------------------------------------------------------------------------------
// Images

struct Plane { // Four float channels, 0 to 1.
    int width = 0, height = 0;
    std::vector<float> v;
    Plane() = default;
    Plane(int w, int h) : width(w), height(h), v(std::size_t(w) * h * 4, 0.0f) {}
    float* at(int x, int y) { return v.data() + (std::size_t(y) * width + x) * 4; }
    const float* at(int x, int y) const { return v.data() + (std::size_t(y) * width + x) * 4; }
};
Plane from_bytes(const Bytes& rgba, int w, int h) {
    Plane p(w, h);
    for (std::size_t i = 0; i < rgba.size(); ++i) p.v[i] = rgba[i] / 255.0f;
    return p;
}
Bytes to_bytes(const Plane& p) {
    Bytes b(p.v.size());
    for (std::size_t i = 0; i < b.size(); ++i) b[i] = std::uint8_t(std::lround(std::clamp(p.v[i], 0.0f, 1.0f) * 255.0f));
    return b;
}
int wrapped(int i, int n, unsigned mode) {
    if (mode == 1) { i %= n; return i < 0 ? i + n : i; }
    if (mode == 2) { const int period = 2 * n; i %= period; if (i < 0) i += period; return i < n ? i : period - 1 - i; }
    return std::clamp(i, 0, n - 1);
}
// Colour under transparent texels comes from the nearest texels that have one, so that neither
// the scaler nor the filters draw the dark rim an undefined colour leaves around a cutout.
void bleed(Plane& p) {
    const int w = p.width, h = p.height;
    std::vector<std::uint8_t> known(std::size_t(w) * h);
    std::size_t missing = 0;
    for (int i = 0; i < w * h; ++i) { known[i] = p.v[std::size_t(i) * 4 + 3] > 0.03f; missing += !known[i]; }
    if (missing == std::size_t(w) * h) return;
    for (int pass = 0; missing && pass < w + h; ++pass) {
        std::vector<std::uint8_t> next = known;
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) {
                if (known[std::size_t(y) * w + x]) continue;
                float sum[3] = {0, 0, 0};
                int count = 0;
                for (int dy = -1; dy <= 1; ++dy)
                    for (int dx = -1; dx <= 1; ++dx) {
                        const int nx = x + dx, ny = y + dy;
                        if (nx < 0 || ny < 0 || nx >= w || ny >= h || !known[std::size_t(ny) * w + nx]) continue;
                        const float* c = p.at(nx, ny);
                        sum[0] += c[0]; sum[1] += c[1]; sum[2] += c[2]; ++count;
                    }
                if (!count) continue;
                float* c = p.at(x, y);
                for (int i = 0; i < 3; ++i) c[i] = sum[i] / count;
                next[std::size_t(y) * w + x] = 1; --missing;
            }
        known.swap(next);
    }
}
// Half the size: each texel the mean of four, colour weighted by how opaque they are.
Plane halve(const Plane& p) {
    Plane out(std::max(1, p.width / 2), std::max(1, p.height / 2));
    for (int y = 0; y < out.height; ++y)
        for (int x = 0; x < out.width; ++x) {
            float sum[4] = {0, 0, 0, 0}, plain[3] = {0, 0, 0}, weight = 0;
            for (int dy = 0; dy < 2; ++dy)
                for (int dx = 0; dx < 2; ++dx) {
                    const float* c = p.at(std::min(2 * x + dx, p.width - 1), std::min(2 * y + dy, p.height - 1));
                    for (int i = 0; i < 3; ++i) { sum[i] += c[i] * c[3]; plain[i] += c[i]; }
                    sum[3] += c[3]; weight += c[3];
                }
            float* to = out.at(x, y);
            for (int i = 0; i < 3; ++i) to[i] = weight > 0.004f ? sum[i] / weight : plain[i] / 4;
            to[3] = sum[3] / 4;
        }
    return out;
}
// Smooth enlargement by a whole factor (bilinear, texel centres aligned), honouring the wrap.
Plane enlarge(const Plane& p, int factor, unsigned wrap_s, unsigned wrap_t) {
    Plane out(p.width * factor, p.height * factor);
    for (int y = 0; y < out.height; ++y) {
        const float sy = (y + 0.5f) / factor - 0.5f;
        const int y0 = int(std::floor(sy));
        const float fy = sy - y0;
        for (int x = 0; x < out.width; ++x) {
            const float sx = (x + 0.5f) / factor - 0.5f;
            const int x0 = int(std::floor(sx));
            const float fx = sx - x0;
            const float* a = p.at(wrapped(x0, p.width, wrap_s), wrapped(y0, p.height, wrap_t));
            const float* b = p.at(wrapped(x0 + 1, p.width, wrap_s), wrapped(y0, p.height, wrap_t));
            const float* c = p.at(wrapped(x0, p.width, wrap_s), wrapped(y0 + 1, p.height, wrap_t));
            const float* d = p.at(wrapped(x0 + 1, p.width, wrap_s), wrapped(y0 + 1, p.height, wrap_t));
            float* to = out.at(x, y);
            for (int i = 0; i < 4; ++i) to[i] = (a[i] * (1 - fx) + b[i] * fx) * (1 - fy) + (c[i] * (1 - fx) + d[i] * fx) * fy;
        }
    }
    return out;
}

// ---------------------------------------------------------------------------------------------
// The scaler

// One VideoToolbox session per input size; 4x, three channels at a time.
struct Scaler {
    struct Session { VTFrameProcessor* processor; VTSuperResolutionScalerConfiguration* configuration; OSType format; };
    std::map<std::pair<int, int>, Session> sessions;
    double seconds = 0;
    std::size_t runs = 0;

    Session& session(int w, int h) {
        const auto found = sessions.find({w, h});
        if (found != sessions.end()) return found->second;
        if (sessions.size() >= 12) { // Each holds a model in memory.
            for (auto& s : sessions) [s.second.processor endSession];
            sessions.clear();
        }
        auto* configuration = [[VTSuperResolutionScalerConfiguration alloc] initWithFrameWidth:w frameHeight:h scaleFactor:4
            inputType:VTSuperResolutionScalerConfigurationInputTypeImage usePrecomputedFlow:NO
            qualityPrioritization:VTSuperResolutionScalerConfigurationQualityPrioritizationNormal
            revision:VTSuperResolutionScalerConfigurationRevision1];
        if (!configuration) fail("the scaler does not take " + std::to_string(w) + "x" + std::to_string(h) + " images");
        if (configuration.configurationModelStatus != VTSuperResolutionScalerConfigurationModelStatusReady) {
            std::fprintf(stderr, "hdpack: the system is fetching the scaler's model\n");
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSError* failure = nil;
            [configuration downloadConfigurationModelWithCompletionHandler:^(NSError* e) { failure = e; dispatch_semaphore_signal(done); }];
            if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 900 * NSEC_PER_SEC)) || failure)
                fail(std::string("the scaler's model is not available: ") + (failure ? failure.localizedDescription.UTF8String : "timed out"));
        }
        auto* processor = [[VTFrameProcessor alloc] init];
        NSError* error = nil;
        if (![processor startSessionWithConfiguration:configuration error:&error]) fail(std::string("scaler session: ") + error.localizedDescription.UTF8String);
        Session s{processor, configuration, [configuration.frameSupportedPixelFormats.firstObject unsignedIntValue]};
        return sessions.emplace(std::make_pair(w, h), s).first->second;
    }
    // channels: which three planes of source go in as red, green and blue (alpha travels as grey).
    void run(const Plane& source, Plane& out, bool alpha) {
        const int w = source.width, h = source.height;
        auto& s = session(w, h);
        CVPixelBufferRef from = nullptr, to = nullptr;
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, s.format, (__bridge CFDictionaryRef)s.configuration.sourcePixelBufferAttributes, &from);
        CVPixelBufferCreate(kCFAllocatorDefault, w * 4, h * 4, s.format, (__bridge CFDictionaryRef)s.configuration.destinationPixelBufferAttributes, &to);
        if (!from || !to) fail("scaler buffers");
        CVPixelBufferLockBaseAddress(from, 0);
        {
            auto* base = static_cast<std::uint8_t*>(CVPixelBufferGetBaseAddress(from));
            const std::size_t stride = CVPixelBufferGetBytesPerRow(from);
            for (int y = 0; y < h; ++y) {
                auto* row = reinterpret_cast<_Float16*>(base + y * stride);
                for (int x = 0; x < w; ++x) {
                    const float* c = source.at(x, y);
                    for (int i = 0; i < 3; ++i) row[x * 4 + i] = static_cast<_Float16>(alpha ? c[3] : c[i]);
                    row[x * 4 + 3] = static_cast<_Float16>(1.0f);
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(from, 0);
        auto* source_frame = [[VTFrameProcessorFrame alloc] initWithBuffer:from presentationTimeStamp:CMTimeMake(0, 30)];
        auto* destination_frame = [[VTFrameProcessorFrame alloc] initWithBuffer:to presentationTimeStamp:CMTimeMake(0, 30)];
        auto* parameters = [[VTSuperResolutionScalerParameters alloc] initWithSourceFrame:source_frame previousFrame:nil previousOutputFrame:nil
            opticalFlow:nil submissionMode:VTSuperResolutionScalerParametersSubmissionModeRandom destinationFrame:destination_frame];
        NSError* error = nil;
        const CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        if (!parameters || ![s.processor processWithParameters:parameters error:&error])
            fail(std::string("scaler: ") + (error ? error.localizedDescription.UTF8String : "no parameters"));
        seconds += CFAbsoluteTimeGetCurrent() - began; ++runs;
        CVPixelBufferLockBaseAddress(to, kCVPixelBufferLock_ReadOnly);
        {
            auto* base = static_cast<std::uint8_t*>(CVPixelBufferGetBaseAddress(to));
            const std::size_t stride = CVPixelBufferGetBytesPerRow(to);
            for (int y = 0; y < h * 4; ++y) {
                auto* row = reinterpret_cast<_Float16*>(base + y * stride);
                for (int x = 0; x < w * 4; ++x) {
                    float* c = out.at(x, y);
                    if (alpha) c[3] = (float(row[x * 4]) + float(row[x * 4 + 1]) + float(row[x * 4 + 2])) / 3;
                    else for (int i = 0; i < 3; ++i) c[i] = float(row[x * 4 + i]);
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(to, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(from); CVPixelBufferRelease(to);
    }
};

constexpr int border = 8;

// The texture four times larger. The scaler sees it with a border taken from across its edges
// (repeated, mirrored or clamped as the game samples it), so tiles still meet.
Plane scale4(Scaler& scaler, const Plane& original, const Texture& t) {
    const int w = original.width, h = original.height;
    Plane padded(w + 2 * border, h + 2 * border);
    for (int y = 0; y < padded.height; ++y)
        for (int x = 0; x < padded.width; ++x)
            std::memcpy(padded.at(x, y), original.at(wrapped(x - border, w, t.wrap_s), wrapped(y - border, h, t.wrap_t)), 4 * sizeof(float));
    Plane large(padded.width * 4, padded.height * 4);
    scaler.run(padded, large, false);
    if (t.opaque) for (std::size_t i = 3; i < large.v.size(); i += 4) large.v[i] = 1.0f;
    else scaler.run(padded, large, true);
    Plane out(w * 4, h * 4);
    for (int y = 0; y < out.height; ++y)
        std::memcpy(out.at(0, y), large.at(border * 4, y + border * 4), std::size_t(out.width) * 4 * sizeof(float));
    return out;
}

// The levels of a texture's larger image, largest first. Level log2(factor) is the game's own
// texture; the larger ones are corrected until halving them gives it back.
std::vector<Plane> levels_of(Scaler* scaler, const Texture& t, const std::string& cache) {
    Plane original = from_bytes(t.rgba, t.width, t.height);
    if (!t.opaque) bleed(original);
    Plane large;
    char name[64];
    std::snprintf(name, sizeof name, "/%016llx.x4", static_cast<unsigned long long>(t.key));
    const std::string cached = cache.empty() || !scaler ? std::string() : cache + name;
    bool have = false;
    if (!cached.empty())
        if (std::FILE* f = std::fopen(cached.c_str(), "rb")) {
            Bytes bytes(std::size_t(t.width) * 4 * t.height * 4 * 4);
            have = std::fread(bytes.data(), 1, bytes.size(), f) == bytes.size();
            std::fclose(f);
            if (have) large = from_bytes(bytes, t.width * 4, t.height * 4);
        }
    if (!have) {
        large = scaler ? scale4(*scaler, original, t) : enlarge(original, 4, t.wrap_s, t.wrap_t);
        if (!cached.empty())
            if (std::FILE* f = std::fopen(cached.c_str(), "wb")) {
                const Bytes bytes = to_bytes(large);
                std::fwrite(bytes.data(), 1, bytes.size(), f);
                std::fclose(f);
            }
    }
    if (t.factor == 2) large = halve(large);
    // The scaler must not shift colour or brightness: reduced to the original's size, the result
    // is compared with it, and the difference, smoothed over a texel's neighbours, is put back.
    // Smoothed, because texel-sized differences are mostly the block noise of the game's
    // compression, which the scaler rightly leaves out.
    {
        Plane reduced = large;
        for (int f = t.factor; f > 1; f /= 2) reduced = halve(reduced);
        Plane difference(t.width, t.height), smoothed(t.width, t.height);
        for (std::size_t i = 0; i < difference.v.size(); ++i) difference.v[i] = original.v[i] - reduced.v[i];
        for (int y = 0; y < t.height; ++y)
            for (int x = 0; x < t.width; ++x)
                for (int c = 0; c < 4; ++c) {
                    float sum = 0;
                    for (int dy = -1; dy <= 1; ++dy)
                        for (int dx = -1; dx <= 1; ++dx) sum += difference.at(wrapped(x + dx, t.width, t.wrap_s), wrapped(y + dy, t.height, t.wrap_t))[c];
                    smoothed.at(x, y)[c] = sum / 9;
                }
        const Plane spread = enlarge(smoothed, t.factor, t.wrap_s, t.wrap_t);
        for (std::size_t i = 0; i < large.v.size(); ++i) large.v[i] = std::clamp(large.v[i] + spread.v[i], 0.0f, 1.0f);
    }
    std::vector<Plane> levels;
    levels.push_back(std::move(large));
    while (levels.back().width > t.width) levels.push_back(halve(levels.back()));
    levels.back() = original;
    while (levels.back().width > 1 || levels.back().height > 1) levels.push_back(halve(levels.back()));
    return levels;
}

// ---------------------------------------------------------------------------------------------
// BC1 and BC3

int expand5(int v) { return (v << 3) | (v >> 2); }
int expand6(int v) { return (v << 2) | (v >> 4); }
// For a block of one colour: the two endpoints whose third-way mix is nearest each value.
std::uint8_t match5[256][2], match6[256][2];
void prepare_matches() {
    for (int bits = 5; bits <= 6; ++bits)
        for (int v = 0; v < 256; ++v) {
            int best = 1 << 30;
            const int size = 1 << bits;
            for (int a = 0; a < size; ++a)
                for (int b = 0; b < size; ++b) {
                    const int ea = bits == 5 ? expand5(a) : expand6(a), eb = bits == 5 ? expand5(b) : expand6(b);
                    // Endpoints far apart amplify a decoder's rounding differences.
                    const int error = std::abs((2 * ea + eb + 1) / 3 - v) * 100 + std::abs(ea - eb) * 3;
                    if (error < best) { best = error; (bits == 5 ? match5 : match6)[v][0] = std::uint8_t(a); (bits == 5 ? match5 : match6)[v][1] = std::uint8_t(b); }
                }
        }
}
unsigned pack565(const float* c) {
    const int r = std::clamp(int(std::lround(c[0] * 31.0f)), 0, 31), g = std::clamp(int(std::lround(c[1] * 63.0f)), 0, 63),
              b = std::clamp(int(std::lround(c[2] * 31.0f)), 0, 31);
    return unsigned(r << 11 | g << 5 | b);
}
void palette_of(unsigned c0, unsigned c1, float palette[4][3]) {
    const int a[3] = {expand5(c0 >> 11), expand6((c0 >> 5) & 63), expand5(c0 & 31)};
    const int b[3] = {expand5(c1 >> 11), expand6((c1 >> 5) & 63), expand5(c1 & 31)};
    for (int i = 0; i < 3; ++i) {
        palette[0][i] = a[i] / 255.0f; palette[1][i] = b[i] / 255.0f;
        palette[2][i] = ((2 * a[i] + b[i] + 1) / 3) / 255.0f; palette[3][i] = ((a[i] + 2 * b[i] + 1) / 3) / 255.0f;
    }
}
float assign(const float px[16][4], const float weight[16], unsigned c0, unsigned c1, int index[16]) {
    float palette[4][3];
    palette_of(c0, c1, palette);
    float total = 0;
    for (int i = 0; i < 16; ++i) {
        float best = 1e9f;
        for (int k = 0; k < 4; ++k) {
            const float dr = px[i][0] - palette[k][0], dg = px[i][1] - palette[k][1], db = px[i][2] - palette[k][2];
            const float e = dr * dr * 0.30f + dg * dg * 0.59f + db * db * 0.11f;
            if (e < best) { best = e; index[i] = k; }
        }
        total += best * weight[i];
    }
    return total;
}
// The colour half of a block: eight bytes, always in the four-colour layout. strict: BC1 reads
// the layout from the endpoints' order, so they are put in it.
void encode_colour(const float px[16][4], const float weight[16], std::uint8_t* out, bool strict) {
    float mean[3] = {0, 0, 0}, total = 0, low[3] = {1, 1, 1}, high[3] = {0, 0, 0};
    for (int i = 0; i < 16; ++i) {
        for (int c = 0; c < 3; ++c) { mean[c] += px[i][c] * weight[i]; low[c] = std::min(low[c], px[i][c]); high[c] = std::max(high[c], px[i][c]); }
        total += weight[i];
    }
    for (int c = 0; c < 3; ++c) mean[c] /= total;
    unsigned c0 = 0, c1 = 0;
    int index[16];
    if (high[0] - low[0] < 0.002f && high[1] - low[1] < 0.002f && high[2] - low[2] < 0.002f) {
        const int r = int(std::lround(mean[0] * 255)), g = int(std::lround(mean[1] * 255)), b = int(std::lround(mean[2] * 255));
        c0 = unsigned(match5[r][0] << 11 | match6[g][0] << 5 | match5[b][0]);
        c1 = unsigned(match5[r][1] << 11 | match6[g][1] << 5 | match5[b][1]);
        for (int& i : index) i = 2;
    } else {
        float cov[6] = {0, 0, 0, 0, 0, 0};
        for (int i = 0; i < 16; ++i) {
            const float d[3] = {px[i][0] - mean[0], px[i][1] - mean[1], px[i][2] - mean[2]};
            cov[0] += d[0] * d[0] * weight[i]; cov[1] += d[0] * d[1] * weight[i]; cov[2] += d[0] * d[2] * weight[i];
            cov[3] += d[1] * d[1] * weight[i]; cov[4] += d[1] * d[2] * weight[i]; cov[5] += d[2] * d[2] * weight[i];
        }
        float axis[3] = {high[0] - low[0], high[1] - low[1], high[2] - low[2]};
        for (int pass = 0; pass < 8; ++pass) {
            const float next[3] = {cov[0] * axis[0] + cov[1] * axis[1] + cov[2] * axis[2], cov[1] * axis[0] + cov[3] * axis[1] + cov[4] * axis[2],
                                   cov[2] * axis[0] + cov[4] * axis[1] + cov[5] * axis[2]};
            const float length = std::sqrt(next[0] * next[0] + next[1] * next[1] + next[2] * next[2]);
            if (length < 1e-12f) break;
            for (int c = 0; c < 3; ++c) axis[c] = next[c] / length;
        }
        float least = 1e9f, most = -1e9f;
        for (int i = 0; i < 16; ++i) {
            if (weight[i] <= 0) continue;
            const float along = (px[i][0] - mean[0]) * axis[0] + (px[i][1] - mean[1]) * axis[1] + (px[i][2] - mean[2]) * axis[2];
            least = std::min(least, along); most = std::max(most, along);
        }
        float e0[3], e1[3];
        for (int c = 0; c < 3; ++c) { e0[c] = std::clamp(mean[c] + axis[c] * most, 0.0f, 1.0f); e1[c] = std::clamp(mean[c] + axis[c] * least, 0.0f, 1.0f); }
        c0 = pack565(e0); c1 = pack565(e1);
        float error = assign(px, weight, c0, c1, index);
        // Least squares: the endpoints that suit the indices, then the indices that suit them.
        static const float share[4] = {1.0f, 0.0f, 2.0f / 3, 1.0f / 3};
        for (int pass = 0; pass < 4; ++pass) {
            float aa = 0, ab = 0, bb = 0, ax[3] = {0, 0, 0}, bx[3] = {0, 0, 0};
            for (int i = 0; i < 16; ++i) {
                const float a = share[index[i]], b = 1 - a, wgt = weight[i];
                aa += a * a * wgt; ab += a * b * wgt; bb += b * b * wgt;
                for (int c = 0; c < 3; ++c) { ax[c] += a * px[i][c] * wgt; bx[c] += b * px[i][c] * wgt; }
            }
            const float det = aa * bb - ab * ab;
            if (std::fabs(det) < 1e-9f) break;
            float n0[3], n1[3];
            for (int c = 0; c < 3; ++c) {
                n0[c] = std::clamp((bb * ax[c] - ab * bx[c]) / det, 0.0f, 1.0f);
                n1[c] = std::clamp((aa * bx[c] - ab * ax[c]) / det, 0.0f, 1.0f);
            }
            const unsigned t0 = pack565(n0), t1 = pack565(n1);
            int trial[16];
            const float trial_error = assign(px, weight, t0, t1, trial);
            if (trial_error >= error) break;
            error = trial_error; c0 = t0; c1 = t1;
            std::memcpy(index, trial, sizeof index);
        }
    }
    if (strict) {
        if (c0 < c1) {
            std::swap(c0, c1);
            for (int& i : index) i ^= 1;
        } else if (c0 == c1) {
            // Equal endpoints read as the three-colour layout, whose first entry is the colour.
            for (int& i : index) i = 0;
        }
    }
    out[0] = std::uint8_t(c0); out[1] = std::uint8_t(c0 >> 8); out[2] = std::uint8_t(c1); out[3] = std::uint8_t(c1 >> 8);
    std::uint32_t bits = 0;
    for (int i = 0; i < 16; ++i) bits |= std::uint32_t(index[i]) << (2 * i);
    for (int i = 0; i < 4; ++i) out[4 + i] = std::uint8_t(bits >> (8 * i));
}
void encode_alpha(const float px[16][4], std::uint8_t* out) {
    int value[16], low = 255, high = 0;
    for (int i = 0; i < 16; ++i) { value[i] = int(std::lround(std::clamp(px[i][3], 0.0f, 1.0f) * 255)); low = std::min(low, value[i]); high = std::max(high, value[i]); }
    out[0] = std::uint8_t(high); out[1] = std::uint8_t(low);
    std::uint64_t bits = 0;
    if (high > low) {
        int steps[8];
        steps[0] = high; steps[1] = low;
        for (int i = 2; i < 8; ++i) steps[i] = ((8 - i) * high + (i - 1) * low + 3) / 7;
        for (int i = 0; i < 16; ++i) {
            int best = 0;
            for (int k = 1; k < 8; ++k) if (std::abs(value[i] - steps[k]) < std::abs(value[i] - steps[best])) best = k;
            bits |= std::uint64_t(best) << (3 * i);
        }
    }
    for (int i = 0; i < 6; ++i) out[2 + i] = std::uint8_t(bits >> (8 * i));
}
// encoding: 0 RGBA8, 1 BC1, 2 BC3 (the runtime's hd::Encoding).
void encode_level(const Plane& p, int encoding, Bytes& out) {
    if (encoding == 0) {
        const Bytes bytes = to_bytes(p);
        out.insert(out.end(), bytes.begin(), bytes.end());
        return;
    }
    for (int by = 0; by < p.height; by += 4)
        for (int bx = 0; bx < p.width; bx += 4) {
            float px[16][4], weight[16];
            for (int i = 0; i < 16; ++i) {
                const float* c = p.at(std::min(bx + i % 4, p.width - 1), std::min(by + i / 4, p.height - 1));
                for (int k = 0; k < 4; ++k) px[i][k] = std::clamp(c[k], 0.0f, 1.0f);
                // Colour matters where it shows; a floor keeps the fit defined in clear blocks.
                weight[i] = encoding == 2 ? px[i][3] + 0.02f : 1.0f;
            }
            std::uint8_t block[16];
            if (encoding == 2) { encode_alpha(px, block); encode_colour(px, weight, block + 8, false); }
            else encode_colour(px, weight, block, true);
            out.insert(out.end(), block, block + (encoding == 2 ? 16 : 8));
        }
}

// ---------------------------------------------------------------------------------------------
// Pictures for the eye

bool save_png(const std::string& path, const Bytes& rgba, int w, int h) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithData(nullptr, rgba.data(), rgba.size(), nullptr);
    CGImageRef image = CGImageCreate(w, h, 8, 32, std::size_t(w) * 4, space, CGBitmapInfo(kCGImageAlphaNoneSkipLast) | kCGBitmapByteOrder32Big,
                                     provider, nullptr, false, kCGRenderingIntentDefault);
    NSURL* url = [NSURL fileURLWithPath:@(path.c_str())];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, nullptr);
    bool ok = false;
    if (destination) {
        CGImageDestinationAddImage(destination, image, nullptr);
        ok = CGImageDestinationFinalize(destination);
        CFRelease(destination);
    }
    CGImageRelease(image); CGDataProviderRelease(provider); CGColorSpaceRelease(space);
    return ok;
}
struct Canvas {
    int width, height;
    Bytes rgba;
    Canvas(int w, int h) : width(w), height(h), rgba(std::size_t(w) * h * 4, 255) {
        for (std::size_t i = 0; i < rgba.size(); i += 4) { rgba[i] = 34; rgba[i + 1] = 34; rgba[i + 2] = 38; }
    }
    void set(int x, int y, int r, int g, int b) {
        if (x < 0 || y < 0 || x >= width || y >= height) return;
        std::uint8_t* p = rgba.data() + (std::size_t(y) * width + x) * 4;
        p[0] = std::uint8_t(r); p[1] = std::uint8_t(g); p[2] = std::uint8_t(b);
    }
    // The image over a checkerboard, fitted to a box with whole texels where it is enlarged.
    void image(const Bytes& source, int w, int h, int x0, int y0, int box_w, int box_h, bool smooth = false) {
        const float scale = std::min(float(box_w) / w, float(box_h) / h);
        const int out_w = std::max(1, int(w * scale)), out_h = std::max(1, int(h * scale));
        for (int y = 0; y < out_h; ++y)
            for (int x = 0; x < out_w; ++x) {
                float c[4];
                if (smooth && scale < 1) { // Mean of the texels under the pixel.
                    const int sx0 = int(x / scale), sy0 = int(y / scale), sx1 = std::max(sx0 + 1, int((x + 1) / scale)), sy1 = std::max(sy0 + 1, int((y + 1) / scale));
                    float sum[4] = {0, 0, 0, 0};
                    int count = 0;
                    for (int sy = sy0; sy < std::min(sy1, h); ++sy)
                        for (int sx = sx0; sx < std::min(sx1, w); ++sx) {
                            const std::uint8_t* s = source.data() + (std::size_t(sy) * w + sx) * 4;
                            for (int i = 0; i < 4; ++i) sum[i] += s[i];
                            ++count;
                        }
                    for (int i = 0; i < 4; ++i) c[i] = count ? sum[i] / count : 0;
                } else {
                    const std::uint8_t* s = source.data() + (std::size_t(std::min(h - 1, int(y / scale))) * w + std::min(w - 1, int(x / scale))) * 4;
                    for (int i = 0; i < 4; ++i) c[i] = s[i];
                }
                const int check = ((x / 6 + y / 6) & 1) ? 150 : 100;
                const float a = c[3] / 255.0f;
                set(x0 + x, y0 + y, int(c[0] * a + check * (1 - a)), int(c[1] * a + check * (1 - a)), int(c[2] * a + check * (1 - a)));
            }
    }
    void text(const std::string& s, int x, int y, int r = 235, int g = 235, int b = 235) {
        static const char* glyphs = "0123456789abcdefx. :-";
        static const std::uint16_t shapes[] = {0x7b6f, 0x2c97, 0x73e7, 0x73cf, 0x5bc9, 0x79cf, 0x79ef, 0x7249, 0x7bef, 0x7bcf, 0x2bed, 0x6bae, 0x3923, 0x6b6e,
                                                0x79a7, 0x79a4, 0x5aad, 0x0002, 0x0000, 0x0410, 0x01c0};
        for (char ch : s) {
            const char* found = std::strchr(glyphs, ch);
            const std::uint16_t shape = found ? shapes[found - glyphs] : 0;
            for (int row = 0; row < 5; ++row)
                for (int col = 0; col < 3; ++col)
                    if (shape & (1 << (14 - row * 3 - col)))
                        for (int dy = 0; dy < 2; ++dy) for (int dx = 0; dx < 2; ++dx) set(x + col * 2 + dx, y + row * 2 + dy, r, g, b);
            x += 8;
        }
    }
};

struct Options {
    std::string rules, cache, report, encoding = "bc", kind;
    int from = 0, count = 400;
    bool plain = false;
    std::vector<std::string> dumps;
};
Options options_from(int argc, char** argv, int first) {
    Options o;
    for (int i = first; i < argc; ++i) {
        const std::string a = argv[i];
        auto value = [&] { if (i + 1 >= argc) fail(a + " needs a value"); return std::string(argv[++i]); };
        if (a == "--rules") o.rules = value();
        else if (a == "--cache") o.cache = value();
        else if (a == "--report") o.report = value();
        else if (a == "--encoding") o.encoding = value();
        else if (a == "--class") o.kind = value();
        else if (a == "--from") o.from = std::atoi(value().c_str());
        else if (a == "--count") o.count = std::atoi(value().c_str());
        else if (a == "--plain") o.plain = true;
        else if (a.rfind("--", 0) == 0) fail("unknown option " + a);
        else o.dumps.push_back(a);
    }
    if (o.dumps.empty()) fail("no dump given");
    return o;
}

} // namespace

int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc < 3) fail("usage: hdpack list|sheet|view|build ... (see the top of hdpack.mm)");
        const std::string command = argv[1];
        const int first = command == "list" ? 2 : command == "view" ? 4 : 3;
        if (argc <= first) fail("too few arguments");
        const Options o = options_from(argc, argv, first);
        const Rules rules = read_rules(o.rules);
        std::map<std::uint64_t, Texture> textures;
        for (const auto& dump : o.dumps) read_dump(dump, textures);
        for (auto& entry : textures) classify(entry.second, rules);
        const auto list = ordered(textures);

        if (command == "list") {
            int number = 0;
            for (const Texture* t : list)
                std::printf("%5d %016llx %4dx%-4d fmt %2u lv %u wrap %u%u %-8s x%d %s%s\n", number++, static_cast<unsigned long long>(t->key), t->width, t->height,
                            t->format, t->levels, t->wrap_s, t->wrap_t, t->kind.c_str(), t->factor, t->opaque ? "" : "alpha ", t->why.c_str());
            return 0;
        }
        if (command == "sheet") {
            std::vector<std::pair<int, const Texture*>> shown;
            for (int i = 0; i < int(list.size()); ++i)
                if ((o.kind.empty() || list[i]->kind == o.kind) && i >= o.from && int(shown.size()) < o.count) shown.push_back({i, list[i]});
            const int columns = 16, cell = 100, label = 14;
            const int rows = (int(shown.size()) + columns - 1) / columns;
            Canvas canvas(columns * cell, std::max(1, rows) * (cell + label));
            for (int i = 0; i < int(shown.size()); ++i) {
                const Texture* t = shown[i].second;
                const int x = i % columns * cell, y = i / columns * (cell + label);
                canvas.image(t->rgba, t->width, t->height, x + 2, y + label, cell - 4, cell - 4, true);
                canvas.text(std::to_string(shown[i].first) + " " + std::to_string(t->width) + "x" + std::to_string(t->height), x + 2, y + 2,
                            t->factor == 4 ? 255 : 235, t->factor == 1 ? 120 : 235, t->factor == 4 ? 120 : t->factor == 1 ? 120 : 235);
            }
            if (!save_png(argv[2], canvas.rgba, canvas.width, canvas.height)) fail(std::string("cannot write ") + argv[2]);
            std::fprintf(stderr, "hdpack: %zu textures on the sheet\n", shown.size());
            return 0;
        }
        prepare_matches();
        Scaler scaler;
        Scaler* ai = o.plain ? nullptr : &scaler;
        if (ai && !VTSuperResolutionScalerConfiguration.isSupported) fail("this Mac has no super-resolution scaler; --plain enlarges without it");
        if (!o.cache.empty()) [[NSFileManager defaultManager] createDirectoryAtPath:@(o.cache.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];

        if (command == "view") {
            const std::uint64_t key = std::strtoull(argv[2], nullptr, 16);
            const auto found = textures.find(key);
            if (found == textures.end()) fail("no such texture in the dumps");
            Texture t = found->second;
            if (t.factor == 1) t.factor = 4;
            const auto levels = levels_of(ai, t, o.cache);
            const Plane smooth = enlarge(from_bytes(t.rgba, t.width, t.height), t.factor, t.wrap_s, t.wrap_t);
            const int w = levels[0].width, h = levels[0].height;
            const int zoom = std::max(1, 512 / std::max(w, h));
            Canvas canvas(3 * (w * zoom + 8), h * zoom + 8);
            canvas.image(t.rgba, t.width, t.height, 4, 4, w * zoom, h * zoom);
            canvas.image(to_bytes(smooth), w, h, w * zoom + 12, 4, w * zoom, h * zoom);
            canvas.image(to_bytes(levels[0]), w, h, 2 * (w * zoom + 8) + 4, 4, w * zoom, h * zoom);
            if (!save_png(argv[3], canvas.rgba, canvas.width, canvas.height)) fail(std::string("cannot write ") + argv[3]);
            return 0;
        }
        if (command != "build") fail("unknown command " + command);

        struct Packed { std::uint64_t key; int width, height, levels, encoding, shift; Bytes bytes; };
        std::vector<Packed> packed;
        std::map<std::string, std::pair<int, std::size_t>> by_reason;
        std::FILE* report = o.report.empty() ? nullptr : std::fopen(o.report.c_str(), "w");
        std::size_t done = 0, original_bytes = 0;
        for (const Texture* t : list) {
            ++by_reason[(t->factor == 1 ? "left: " : t->factor == 2 ? "2x: " : "4x: ") + t->why].first;
            if (report) std::fprintf(report, "%016llx %dx%d fmt %u %s x%d %s\n", static_cast<unsigned long long>(t->key), t->width, t->height, t->format,
                                     t->kind.c_str(), t->factor, t->why.c_str());
            if (t->factor == 1) continue;
            const auto levels = levels_of(ai, *t, o.cache);
            Packed p;
            p.key = t->key; p.width = levels[0].width; p.height = levels[0].height; p.levels = int(levels.size());
            p.shift = t->factor == 4 ? 2 : 1;
            // S3TC wants whole blocks in the largest level.
            p.encoding = o.encoding == "rgba" || p.width % 4 || p.height % 4 ? 0 : t->opaque ? 1 : 2;
            for (const auto& level : levels) encode_level(level, p.encoding, p.bytes);
            by_reason[(t->factor == 2 ? "2x: " : "4x: ") + t->why].second += p.bytes.size();
            original_bytes += t->rgba.size();
            packed.push_back(std::move(p));
            if (++done % 25 == 0) std::fprintf(stderr, "hdpack: %zu images, %.0f s in the scaler\n", done, scaler.seconds);
        }
        if (report) std::fclose(report);
        std::sort(packed.begin(), packed.end(), [](const Packed& a, const Packed& b) { return a.key < b.key; });
        Bytes head;
        head.insert(head.end(), {'G', 'C', 'H', 'D', 'P', 'A', 'C', 'K'});
        put32(head, 1); put32(head, std::uint32_t(packed.size()));
        std::uint64_t offset = 16 + 32ull * packed.size();
        for (const auto& p : packed) {
            put64(head, p.key); put64(head, offset); put32(head, std::uint32_t(p.bytes.size()));
            put16(head, unsigned(p.width)); put16(head, unsigned(p.height));
            head.push_back(std::uint8_t(p.levels)); head.push_back(std::uint8_t(p.encoding)); head.push_back(std::uint8_t(p.shift)); head.push_back(0);
            put32(head, 0);
            offset += p.bytes.size();
        }
        std::FILE* out = std::fopen(argv[2], "wb");
        if (!out) fail(std::string("cannot write ") + argv[2]);
        std::fwrite(head.data(), 1, head.size(), out);
        for (const auto& p : packed) std::fwrite(p.bytes.data(), 1, p.bytes.size(), out);
        std::fclose(out);
        for (const auto& reason : by_reason)
            std::printf("%5d  %-28s %7.1f MiB\n", reason.second.first, reason.first.c_str(), reason.second.second / 1048576.0);
        std::printf("%zu of %zu textures enlarged; pack %.1f MiB, their originals %.1f MiB as RGBA8; %zu scaler runs, %.0f s\n", packed.size(), list.size(),
                    offset / 1048576.0, original_bytes / 1048576.0, scaler.runs, scaler.seconds);
    }
    return 0;
}
