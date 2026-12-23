// Private MultitouchSupport.framework interface (same layout MiddleClick and others use).
#include <CoreFoundation/CoreFoundation.h>

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint pos, vel; } MTReadout;

typedef struct {
    int frame;
    double timestamp;
    int identifier, state, fingerId, handId;
    MTReadout normalized;   // 0..1, origin bottom-left
    float size;
    int zero1;
    float angle, majorAxis, minorAxis;
    MTReadout mm;
    int zero2[2];
    float unk2;
} MTFinger;

typedef void *MTDeviceRef;
typedef int (*MTContactCallbackFunction)(MTDeviceRef, MTFinger *, int, double, int);

CFMutableArrayRef MTDeviceCreateList(void);
void MTRegisterContactFrameCallback(MTDeviceRef, MTContactCallbackFunction);
void MTUnregisterContactFrameCallback(MTDeviceRef, MTContactCallbackFunction);
int MTDeviceStart(MTDeviceRef, int);
int MTDeviceStop(MTDeviceRef);
int MTDeviceGetFamilyID(MTDeviceRef, int *);
int MTDeviceGetSensorSurfaceDimensions(MTDeviceRef, int *width, int *height);   // hundredths of a millimetre
