#pragma once

#include <string>
#include <unordered_map>
#include <vector>

#include "model.h"

struct Spring1D {
    float value = 0.0f;
    float velocity = 0.0f;
    float target = 0.0f;

    void snap(float v) {
        value = v;
        target = v;
        velocity = 0.0f;
    }

    void setTarget(float t, float jumpClamp = 7.0f, float jumpLead = 4.0f) {
        if (std::fabs(t - value) > jumpClamp && jumpClamp > 0.0f) {
            value = t - (t > value ? 1.0f : -1.0f) * jumpLead;
            velocity = 0.0f;
        }
        target = t;
    }

    bool step(float dt, float stiffness = 175.0f, float dampingRatio = 0.86f, float eps = 0.0015f) {
        // Semi-implicit spring integration (silky 60-240Hz frame-rate independent)
        dt = clampf(dt, 0.001f, 0.05f);
        float omega = std::sqrt(stiffness);
        float c = 2.0f * dampingRatio * omega;
        int sub = (dt > 0.012f) ? 2 : 1;
        float h = dt / static_cast<float>(sub);
        for (int i = 0; i < sub; ++i) {
            float disp = value - target;
            float acc = -stiffness * disp - c * velocity;
            velocity += acc * h;
            value += velocity * h;
        }
        if (std::fabs(value - target) < eps && std::fabs(velocity) < eps * 6.0f) {
            value = target;
            velocity = 0.0f;
            return false;
        }
        return true;
    }

    bool moving(float eps = 0.012f) const {
        return std::fabs(value - target) > eps || std::fabs(velocity) > 0.08f;
    }
};

struct LayoutHit {
    int itemIndex = -1;
    int virtualIndex = -1; // used by infinite radial wheel
    bool isRadialHub = false;
};

struct LayoutFrameOutput {
    std::vector<CardDrawCmd> cards; // sorted back-to-front by zOrder
    float stripBottomY = 0.0f;
    bool isRadial = false;
    float radialHubX = 0.0f;
    float radialHubY = 0.0f;
    float radialHubRadius = 56.0f;
    float radialProgressNorm = 0.0f;
    bool cameraMoving = false;
    int focusedItemIndex = -1;
};

class LayoutEngine {
public:
    void resetForSnapshot(const PickerSnapshot& snap, bool immediate);
    void onViewModeChanged(const PickerSnapshot& snap);
    void onSelectionChanged(const PickerSnapshot& snap, bool immediate);
    void stepBy(const PickerSnapshot& snap, int delta, int& outNewIndex);
    void stepVertical(const PickerSnapshot& snap, int rowDelta, int& outNewIndex);
    void stepWheel(const PickerSnapshot& snap, int delta, int& outNewIndex);
    void onPointerMove(const PickerSnapshot& snap, float mx, float my, float winW, float winH);
    void onPointerLeave();

    // Advance spring physics & hover animations; returns true if animation is still active
    bool tick(const PickerSnapshot& snap, float dt, float winW, float winH, float reveal);
    LayoutFrameOutput buildFrame(const PickerSnapshot& snap, float winW, float winH, float reveal);
    LayoutHit hitTest(const PickerSnapshot& snap, float mx, float my, float winW, float winH);

    int hoveredIndex() const { return hoveredIdx_; }
    float scrollPos() const { return scrollSpring_.value; }
    int radialTargetVirtual() const { return radialTargetVirtual_; }
    void setRadialTargetVirtual(int vIdx, bool immediate);

    // Optimal concurrent hardware video budget per view style (after scrolling settles)
    static int maxConcurrentVideosFor(const std::string& viewMode);
    static bool isWrappingView(const std::string& viewMode) {
        return viewMode == "radial" || viewMode == "orbit";
    }

private:
    int gridColsFor(const PickerSnapshot& snap, float winW, float winH) const;
    int gridRowsFor(const PickerSnapshot& snap, float winW, float winH) const;
    float hoverAmtFor(int idx) const;

    std::string lastViewMode_ = "slices";
    Spring1D scrollSpring_;
    Spring1D ptrXSpring_;
    Spring1D ptrYSpring_;
    int radialTargetVirtual_ = 0;

    int hoveredIdx_ = -1;
    int hoveredVirtualIdx_ = -1;
    bool hoveredVirtualValid_ = false;
    std::unordered_map<int, float> hoverAmts_;
    std::unordered_map<int, float> radialHoverAmts_;
};
