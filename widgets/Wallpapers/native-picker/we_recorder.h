#pragma once

#include <string>
#include <vector>

struct WeRecordOptions {
    std::string weExePath;
    int width = 1920;
    int height = 1080;
    int fps = 30;
    double durationSec = 4.5;
    int bitrate = 8000000;
    bool force = false;
    bool saveStill = true;
};

struct WeRecordResult {
    bool ok = false;
    bool cached = false;
    bool usedHardwareEncoder = false;
    std::string projectDir;
    std::string mp4Path;
    std::string jpgPath;
    int framesEncoded = 0;
    double elapsedSec = 0.0;
    std::string error;
};

class WeRecorder {
public:
    static std::string weCacheDir();
    static std::string weCacheKey(const std::string& projectDir);
    static std::string resolveWeExe(const std::string& hint);

    // Record one or more Wallpaper Engine Scene/Web projects via offscreen WGC -> bf=0, refs=1 H.264 MP4
    static std::vector<WeRecordResult> recordBatch(
        const std::vector<std::string>& projectDirs,
        const WeRecordOptions& opts,
        const std::string& explicitOutMp4 = "",
        const std::string& explicitOutJpg = "");

    // Self-contained WGC + MF bf=0, refs=1 H.264 MP4 verification test using an offscreen animated window
    static WeRecordResult recordSelfTest(
        const std::string& outMp4Path,
        int width = 1280,
        int height = 720,
        int fps = 30,
        double durationSec = 2.0);
};
