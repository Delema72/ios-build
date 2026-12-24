#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#include <dlfcn.h>
#include <cmath>
#include <cstring>
#include <cstdint>
#include <vector>
#include "imgui.h"
#include "imgui_impl_metal.h"

static NSMutableArray<NSString *> *events;
static CFTimeInterval startedAt;
static NSString *appVersion() {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"unknown";
}
static void record(NSString *message) {
    NSCAssert(NSThread.isMainThread, @"Diagnostics must run on main thread");
    if (!events) events = [NSMutableArray array];
    [events addObject:[NSString stringWithFormat:@"%.2fs  %@", CACurrentMediaTime()-startedAt, message]];
    if (events.count > 64) [events removeObjectAtIndex:0];
    NSLog(@"[RRO diagnostics] %@", message);
}
static double residentMiB() {
    mach_task_basic_info_data_t info = {};
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO,
                  reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS) return -1;
    return (double)info.resident_size / (1024.0*1024.0);
}
static const char *thermalLabel() {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return "Nominal";
        case NSProcessInfoThermalStateFair: return "Fair";
        case NSProcessInfoThermalStateSerious: return "Serious";
        case NSProcessInfoThermalStateCritical: return "Critical";
    }
    return "Unknown";
}


/* Narrow, public-API-only diagnostics. No account data, save writes, or game-specific offsets. */
struct Il2CppDomain; struct Il2CppAssembly; struct Il2CppImage; struct Il2CppClass;
struct Il2CppType; struct Il2CppObject; struct Il2CppException; struct MethodInfo;
struct UnityReadAPI {
    Il2CppDomain *(*domain_get)();
    const Il2CppAssembly **(*domain_get_assemblies)(const Il2CppDomain*,size_t*);
    const Il2CppImage *(*assembly_get_image)(const Il2CppAssembly*);
    const char *(*image_get_name)(const Il2CppImage*);
    const Il2CppImage *(*get_corlib)();
    Il2CppClass *(*class_from_name)(const Il2CppImage*,const char*,const char*);
    const MethodInfo *(*class_get_methods)(Il2CppClass*,void**);
    const char *(*method_get_name)(const MethodInfo*);
    uint32_t (*method_get_param_count)(const MethodInfo*);
    const Il2CppType *(*method_get_param)(const MethodInfo*,uint32_t);
    const Il2CppType *(*method_get_return_type)(const MethodInfo*);
    char *(*type_get_name)(const Il2CppType*);
    void (*free)(void*);
    const Il2CppType *(*class_get_type)(Il2CppClass*);
    Il2CppObject *(*type_get_object)(const Il2CppType*);
    Il2CppObject *(*runtime_invoke)(const MethodInfo*,void*,void**,Il2CppException**);
    void *(*object_unbox)(Il2CppObject*);
    Il2CppClass *(*object_get_class)(Il2CppObject*);
    int32_t (*class_value_size)(Il2CppClass*,uint32_t*);
    void *(*thread_current)();
    uintptr_t (*array_length)(void*);
    uint32_t (*gchandle_new)(Il2CppObject*,bool);
    Il2CppObject *(*gchandle_get_target)(uint32_t);
    void (*gchandle_free)(uint32_t);
    bool bind() {
#define LOAD(n) n=reinterpret_cast<decltype(n)>(dlsym(RTLD_DEFAULT,"il2cpp_" #n)); if(!n) return false
        LOAD(domain_get); LOAD(domain_get_assemblies); LOAD(assembly_get_image); LOAD(image_get_name);
        LOAD(get_corlib); LOAD(class_from_name); LOAD(class_get_methods); LOAD(method_get_name);
        LOAD(method_get_param_count); LOAD(method_get_param); LOAD(method_get_return_type);
        LOAD(type_get_name); LOAD(free); LOAD(class_get_type); LOAD(type_get_object);
        LOAD(runtime_invoke); LOAD(object_unbox); LOAD(object_get_class); LOAD(class_value_size);
        LOAD(thread_current); LOAD(array_length); LOAD(gchandle_new); LOAD(gchandle_get_target); LOAD(gchandle_free);
#undef LOAD
        return true;
    }
    bool typeIs(const Il2CppType *t,const char *expected) {
        if(!t) return false;
        char *name=type_get_name(t);
        bool match=name && strcmp(name,expected)==0;
        if(name) free(name);
        return match;
    }
    Il2CppClass *findClass(const char *module,const char *ns,const char *name) {
        auto domain=domain_get();
        if(!domain) return nullptr;
        size_t count=0; auto assemblies=domain_get_assemblies(domain,&count);
        if(!assemblies || count>1024) return nullptr;
        for(size_t i=0;i<count;i++) {
            auto image=assembly_get_image(assemblies[i]);
            const char *n=image?image_get_name(image):nullptr;
            if(n && strcmp(n,module)==0) return class_from_name(image,ns,name);
        }
        return nullptr;
    }
    const MethodInfo *method(Il2CppClass *c,const char *name,const char *param,const char *result) {
        if(!c) return nullptr;
        void *it=nullptr;
        while(auto m=class_get_methods(c,&it)) {
            const char *n=method_get_name(m);
            if(!n || strcmp(n,name)!=0 || method_get_param_count(m)!=(param?1u:0u)) continue;
            if(param && !typeIs(method_get_param(m,0),param)) continue;
            if(result && !typeIs(method_get_return_type(m),result)) continue;
            return m;
        }
        return nullptr;
    }
    Il2CppObject *invoke(const MethodInfo *m,void *obj,void **args,bool *ok=nullptr) {
        if(ok) *ok=false;
        if(!m) return nullptr;
        Il2CppException *e=nullptr;
        auto r=runtime_invoke(m,obj,args,&e);
        if(e) return nullptr;
        if(ok) *ok=true;
        return r;
    }
    template<typename T> bool unbox(Il2CppObject *value,T &out) {
        if(!value) return false;
        auto c=object_get_class(value);
        uint32_t align=0;
        if(!c || class_value_size(c,&align)!=(int32_t)sizeof(T)) return false;
        void *data=object_unbox(value);
        if(!data) return false;
        std::memcpy(&out,data,sizeof(T));
        return true;
    }
};
static UnityReadAPI unity;
static bool unityReady() {
    return NSThread.isMainThread && unity.bind() && unity.domain_get() && unity.thread_current();
}
static NSMutableArray<NSString *> *benchmarkLog;
static UIButton *recordButton;
static UIButton *fpsButton;
struct BodySample { uint32_t handle; double lastSpeed=-1; double lastTime=0; };
static std::vector<BodySample> sampleBodies;
static const MethodInfo *velocityGetter;
static bool benchmarkRunning;
static NSUInteger benchmarkGeneration;
static CFTimeInterval benchmarkStarted;
static void finishBenchmark(NSString *reason) {
    if(!benchmarkRunning && sampleBodies.empty()) return;
    benchmarkRunning=false; benchmarkGeneration++;
    if(unity.gchandle_free && unity.thread_current && unity.thread_current()) {
        for(auto b:sampleBodies) unity.gchandle_free(b.handle);
    }
    sampleBodies.clear();
    [recordButton setTitle:@"REC" forState:UIControlStateNormal];
    record(reason);
}
static void benchmarkTick(NSUInteger gen,NSUInteger left) {
    if(!benchmarkRunning || gen!=benchmarkGeneration) return;
    if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
       !unity.thread_current()) {finishBenchmark(@"Recording paused: runtime not active");return;}
    CFTimeInterval now=CACurrentMediaTime();
    for(size_t i=0;i<sampleBodies.size();i++) {
        auto &b=sampleBodies[i];
        auto obj=unity.gchandle_get_target(b.handle);
        struct V3 {float x,y,z;} v={};
        if(!obj || !unity.unbox(unity.invoke(velocityGetter,obj,nullptr),v)) continue;
        double speed=std::sqrt((double)v.x*v.x+(double)v.y*v.y+(double)v.z*v.z);
        if(!std::isfinite(speed)) continue;
        double dt=now-b.lastTime;
        NSString *delta=@"n/a";
        if(b.lastSpeed>=0 && dt>0.01) delta=[NSString stringWithFormat:@"%.2f",(speed-b.lastSpeed)/dt];
        [benchmarkLog addObject:[NSString stringWithFormat:@"%.2f,vehicle%zu,%.3f,%@",now-benchmarkStarted,i+1,speed,delta]];
        b.lastSpeed=speed;b.lastTime=now;
    }
    if(left<=1){finishBenchmark(@"Recording complete; copy log");return;}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{benchmarkTick(gen,left-1);});
}
static void startBenchmark() {
    if(benchmarkRunning){finishBenchmark(@"Recording stopped");return;}
    if(!unityReady()){record(@"REC: runtime API unavailable");return;}
    auto wheel=unity.findClass("UnityEngine.VehiclesModule.dll","UnityEngine","WheelCollider");
    if(!wheel) wheel=unity.findClass("UnityEngine.PhysicsModule.dll","UnityEngine","WheelCollider");
    auto collider=unity.findClass("UnityEngine.PhysicsModule.dll","UnityEngine","Collider");
    auto rb=unity.findClass("UnityEngine.PhysicsModule.dll","UnityEngine","Rigidbody");
    auto obj=unity.findClass("UnityEngine.CoreModule.dll","UnityEngine","Object");
    auto corlib=unity.get_corlib();
    auto array=corlib?unity.class_from_name(corlib,"System","Array"):nullptr;
    auto find=unity.method(obj,"FindObjectsOfType","System.Type","UnityEngine.Object[]");
    auto getValue=unity.method(array,"GetValue","System.Int32","System.Object");
    auto getBody=unity.method(collider,"get_attachedRigidbody",nullptr,"UnityEngine.Rigidbody");
    velocityGetter=unity.method(rb,"get_velocity",nullptr,"UnityEngine.Vector3");
    if(!wheel||!find||!getValue||!getBody||!velocityGetter){record(@"REC: matching physics API unavailable");return;}
    auto type=unity.type_get_object(unity.class_get_type(wheel));
    if(!type){record(@"REC: wheel type unavailable");return;}
    void *findArgs[]={type};
    auto found=unity.invoke(find,nullptr,findArgs);
    if(!found){record(@"REC: no wheel list returned");return;}
    uint32_t listHandle=unity.gchandle_new(found,false);
    if(!listHandle){record(@"REC: list unavailable");return;}
    uintptr_t count=unity.array_length(found);
    for(int32_t i=0;i<(int32_t)MIN(count,(uintptr_t)64) && sampleBodies.size()<4;i++) {
        void *args[]={&i};
        auto list=unity.gchandle_get_target(listHandle);
        auto w=list?unity.invoke(getValue,list,args):nullptr;
        auto body=w?unity.invoke(getBody,w,nullptr):nullptr;
        if(!body)continue;
        bool duplicate=false;
        for(auto b:sampleBodies)if(unity.gchandle_get_target(b.handle)==body){duplicate=true;break;}
        if(!duplicate){auto h=unity.gchandle_new(body,false);if(h)sampleBodies.push_back({h});}
    }
    unity.gchandle_free(listHandle);
    if(sampleBodies.empty()){record(@"REC: no active wheel-linked rigidbody");return;}
    benchmarkLog=[NSMutableArray arrayWithObject:@"seconds,body,speed_Unity_units_per_s,delta_speed_units_per_s2"];
    benchmarkStarted=CACurrentMediaTime();benchmarkRunning=true;benchmarkGeneration++;
    [recordButton setTitle:@"STOP" forState:UIControlStateNormal];
    record([NSString stringWithFormat:@"20s physics recording: %zu candidate vehicle(s)",sampleBodies.size()]);
    benchmarkTick(benchmarkGeneration,81);
}
static void requestFrameRate() {
    if(!unityReady()){record(@"FPS: runtime API unavailable");return;}
    NSNumber *flag=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CADisableMinimumFrameDurationOnPhone"];
    record([NSString stringWithFormat:@"Display max %ld Hz; ProMotion plist %@",(long)UIScreen.mainScreen.maximumFramesPerSecond,[flag boolValue]?@"YES":@"NO"]);
    if(UIScreen.mainScreen.maximumFramesPerSecond<120 || ![flag boolValue]){
        record(@"120 FPS unavailable: display or app opt-in");return;
    }
    auto app=unity.findClass("UnityEngine.CoreModule.dll","UnityEngine","Application");
    auto get=unity.method(app,"get_targetFrameRate",nullptr,"System.Int32");
    auto set=unity.method(app,"set_targetFrameRate","System.Int32","System.Void");
    if(!get||!set){record(@"FPS: matching Unity API unavailable");return;}
    int32_t prior=0;
    if(!unity.unbox(unity.invoke(get,nullptr,nullptr),prior)){record(@"FPS: old target unreadable");return;}
    int32_t rate=(prior==120?60:120);void *args[]={&rate};bool ok=false;
    unity.invoke(set,nullptr,args,&ok);
    int32_t actual=0;
    if(ok && unity.unbox(unity.invoke(get,nullptr,nullptr),actual)){
        [fpsButton setTitle:actual==120?@"120 REQ":@"60 REQ" forState:UIControlStateNormal];
        record([NSString stringWithFormat:@"Unity target %d -> %d; real game FPS not measured",prior,actual]);
    }else record(@"FPS: Unity request failed");
}

@interface RROView : MTKView <MTKViewDelegate>
@end
@implementation RROView {
    id<MTLCommandQueue> queue;
    ImGuiContext *ctx;
    CFTimeInterval last;
    CFTimeInterval lastSample;
    double memory;
    BOOL ready;
    BOOL rendered;
}
- (instancetype)initWithFrame:(CGRect)frame {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device || !(self=[super initWithFrame:frame device:device])) return nil;
    self.opaque=NO;
    self.backgroundColor=UIColor.clearColor;
    self.clearColor=MTLClearColorMake(0,0,0,0);
    self.preferredFramesPerSecond=60;
    queue=[device newCommandQueue];
    if (!queue) return nil;
    ctx=ImGui::CreateContext();
    ImGui::SetCurrentContext(ctx);
    ImGui::GetIO().IniFilename=nullptr;
    ImGui::StyleColorsDark();
    ready=ImGui_ImplMetal_Init(device);
    if (!ready) return nil;
    memory=-1;
    self.delegate=self;
    return self;
}
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}
- (void)drawInMTKView:(MTKView *)view {
    if (!ready || !NSThread.isMainThread) return;
    ImGui::SetCurrentContext(ctx);
    auto pass=view.currentRenderPassDescriptor;
    auto drawable=view.currentDrawable;
    if (!pass || !drawable || view.bounds.size.width<=0 || view.bounds.size.height<=0) return;
    auto &io=ImGui::GetIO();
    io.DisplaySize=ImVec2(view.bounds.size.width,view.bounds.size.height);
    io.DisplayFramebufferScale=ImVec2(view.drawableSize.width/view.bounds.size.width,view.drawableSize.height/view.bounds.size.height);
    auto now=CACurrentMediaTime();
    auto elapsed=last?now-last:1.0/60;
    io.DeltaTime=(float)((elapsed>0 && elapsed<0.25)?elapsed:1.0/60);
    last=now;
    if (now-lastSample>=1.0) {
        memory=residentMiB();
        lastSample=now;
    }
    ImGui_ImplMetal_NewFrame(pass);
    ImGui::NewFrame();
    ImGui::SetNextWindowPos(ImVec2(0,0),ImGuiCond_Always);
    ImGui::SetNextWindowSize(io.DisplaySize,ImGuiCond_Always);
    ImGui::Begin("RRO 1.43 | Diagnostics",nullptr,
                 ImGuiWindowFlags_NoResize|ImGuiWindowFlags_NoMove|ImGuiWindowFlags_NoCollapse|ImGuiWindowFlags_NoSavedSettings);
    ImGui::Text("App version: %s",appVersion().UTF8String);
    ImGui::Text("Overlay FPS: %.1f (not game FPS)",io.Framerate);
    ImGui::Text("Overlay frame: %.2f ms",io.Framerate>0?1000.f/io.Framerate:0.f);
    if (memory>=0) ImGui::Text("Process RSS: %.1f MiB",memory);
    else ImGui::TextUnformatted("Process RSS: unavailable");
    ImGui::Text("Thermal: %s",thermalLabel());
    ImGui::Text("Session: %.1f s",now-startedAt);
    ImGui::TextUnformatted("Targets: 9.8s | 9.0s | 2.32s | 20/20");
    ImGui::Separator();
    ImGui::TextUnformatted("Local event log:");
    NSUInteger first=events.count>3?events.count-3:0;
    for(NSUInteger i=first;i<events.count;i++) ImGui::TextUnformatted(events[i].UTF8String);
    ImGui::End();
    ImGui::Render();
    auto cmd=[queue commandBuffer];
    auto enc=[cmd renderCommandEncoderWithDescriptor:pass];
    if (!cmd || !enc) return;
    ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(),cmd,enc);
    [enc endEncoding];
    [cmd presentDrawable:drawable];
    [cmd commit];
    if (!rendered) { rendered=YES; record(@"First Metal frame rendered"); }
}
- (void)dealloc {
    if (ctx) {
        ImGui::SetCurrentContext(ctx);
        if (ready) ImGui_ImplMetal_Shutdown();
        ImGui::DestroyContext(ctx);
    }
}
@end

static RROView *overlay;
static UIButton *toggleButton;
static UIButton *copyButton;
static NSObject *dragTarget;
static UIButton *makeButton(NSString *title,CGRect frame) {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.frame=frame;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.backgroundColor=[UIColor colorWithWhite:0 alpha:0.8];
    b.layer.cornerRadius=8;
    b.autoresizingMask=UIViewAutoresizingFlexibleRightMargin|UIViewAutoresizingFlexibleBottomMargin;
    return b;
}

@interface RRODragController : NSObject
-(void)pan:(UIPanGestureRecognizer*)g;
@end
@implementation RRODragController
-(void)pan:(UIPanGestureRecognizer*)g {
    UIView *parent=toggleButton.superview;
    if(!parent)return;
    CGPoint delta=[g translationInView:parent];
    [g setTranslation:CGPointZero inView:parent];
    CGRect group=toggleButton.frame;
    for(UIView *v in @[copyButton?:toggleButton,recordButton?:toggleButton,fpsButton?:toggleButton,overlay?:toggleButton])
        if(v.superview==parent)group=CGRectUnion(group,v.frame);
    CGRect safe=UIEdgeInsetsInsetRect(parent.bounds,parent.safeAreaInsets);
    CGFloat dx=MIN(MAX(delta.x,CGRectGetMinX(safe)-CGRectGetMinX(group)),CGRectGetMaxX(safe)-CGRectGetMaxX(group));
    CGFloat dy=MIN(MAX(delta.y,CGRectGetMinY(safe)-CGRectGetMinY(group)),CGRectGetMaxY(safe)-CGRectGetMaxY(group));
    for(UIView *v in @[toggleButton,copyButton?:toggleButton,recordButton?:toggleButton,fpsButton?:toggleButton,overlay?:toggleButton])
        if(v.superview==parent) v.frame=CGRectOffset(v.frame,dx,dy);
}
@end

static UIWindow *diagnosticWindow() {
    UIApplication *app=UIApplication.sharedApplication;
    UIWindow *fallback=nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            (scene.activationState!=UISceneActivationStateForegroundActive &&
             scene.activationState!=UISceneActivationStateForegroundInactive)) continue;
        for (UIWindow *w in ((UIWindowScene*)scene).windows) {
            if (w.hidden || w.alpha<=0 || !w.rootViewController) continue;
            if (w.isKeyWindow) return w;
            if (!fallback && w.windowLevel==UIWindowLevelNormal) fallback=w;
        }
    }
    if (fallback) return fallback;
    // Unity applications may use the pre-scene UIApplication lifecycle.
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *w in app.windows) {
        if (w.hidden || w.alpha<=0 || !w.rootViewController) continue;
        if (w.isKeyWindow) return w;
        if (!fallback && w.windowLevel==UIWindowLevelNormal) fallback=w;
    }
    #pragma clang diagnostic pop
    if (fallback) return fallback;
    id<UIApplicationDelegate> delegate=app.delegate;
    if ([delegate respondsToSelector:@selector(window)]) {
        UIWindow *w=delegate.window;
        if (w && !w.hidden && w.alpha>0 && w.rootViewController) return w;
    }
    return nil;
}
static void attachOverlay() {
    if (![appVersion() isEqualToString:@"1.43"]) return;
    if (UIApplication.sharedApplication.applicationState==UIApplicationStateBackground) return;
    UIWindow *window=diagnosticWindow();
    if (!window) return;
    if (toggleButton.superview==window) {
        if (overlay.superview==window) [window bringSubviewToFront:overlay];
        [window bringSubviewToFront:toggleButton];
        if (copyButton.superview==window) [window bringSubviewToFront:copyButton];
        if(recordButton.superview==window)[window bringSubviewToFront:recordButton];
        if(fpsButton.superview==window)[window bringSubviewToFront:fpsButton];
        return;
    }
    CGFloat x=window.safeAreaInsets.left+8,y=window.safeAreaInsets.top+8;
    CGFloat width=MIN(330,window.bounds.size.width-x-window.safeAreaInsets.right-8);
    if (width<180) return;
    [overlay removeFromSuperview]; [toggleButton removeFromSuperview]; [copyButton removeFromSuperview]; [recordButton removeFromSuperview]; [fpsButton removeFromSuperview];
    overlay=nil;
    // UIKit controls are created independently of Metal, so the load marker
    // remains visible even if the ImGui renderer fails to initialize.
    CGFloat bw=(width-12)/4;
    toggleButton=makeButton(@"HUD",CGRectMake(x,y,bw,34));
    toggleButton.backgroundColor=[UIColor colorWithRed:0.1 green:0.45 blue:0.28 alpha:0.95];
    [toggleButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){
        if (!overlay) { record(@"HUD unavailable: Metal init failed"); return; }
        overlay.hidden=!overlay.hidden; overlay.paused=overlay.hidden;
        record(overlay.hidden?@"HUD hidden":@"HUD shown");
    }] forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:toggleButton];
    dragTarget=[RRODragController new];
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:dragTarget action:@selector(pan:)];
    [toggleButton addGestureRecognizer:pan];
    copyButton=makeButton(@"LOG",CGRectMake(x+bw+4,y,bw,34));
    [copyButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){
        record(@"Log copied");
        NSString *header=[NSString stringWithFormat:@"RRO diagnostics | app %@\n",appVersion()];
        NSString *log=[header stringByAppendingString:[events componentsJoinedByString:@"\n"]];
        if(benchmarkLog.count) log=[log stringByAppendingFormat:@"\n--- Physics benchmark (targets: 9.8s / turbo 9.0s / brake 2.32s / handling 20 of 20) ---\n%@",[benchmarkLog componentsJoinedByString:@"\n"]];
        UIPasteboard.generalPasteboard.string=log;
    }] forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:copyButton];
    recordButton=makeButton(@"REC",CGRectMake(x+2*(bw+4),y,bw,34));
    [recordButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){startBenchmark();}] forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:recordButton];
    fpsButton=makeButton(@"120 FPS",CGRectMake(x+3*(bw+4),y,bw,34));
    [fpsButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){requestFrameRate();}] forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:fpsButton];
    record(@"UIKit load marker attached");
    overlay=[[RROView alloc] initWithFrame:CGRectMake(x,y+40,width,208)];
    if (!overlay) {
        [toggleButton setTitle:@"Metal failed" forState:UIControlStateNormal];
        record(@"Metal initialization failed");
        return;
    }
    overlay.userInteractionEnabled=NO;
    overlay.autoresizingMask=UIViewAutoresizingFlexibleRightMargin|UIViewAutoresizingFlexibleBottomMargin;
    [window addSubview:overlay];
    [window bringSubviewToFront:toggleButton];
    [window bringSubviewToFront:copyButton];
    [window bringSubviewToFront:recordButton];
    [window bringSubviewToFront:fpsButton];
    record(@"HUD attached");
}
static NSUInteger retryGeneration;
static void retryAttach(NSUInteger generation, NSUInteger remaining) {
    if (generation!=retryGeneration || !remaining) return;
    attachOverlay();
    if (remaining>1) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.5*NSEC_PER_SEC)),
                                  dispatch_get_main_queue(), ^{retryAttach(generation,remaining-1);});
}
static void scheduleAttach() {
    retryGeneration++;
    retryAttach(retryGeneration,40);
}
__attribute__((constructor)) static void start() {
    NSLog(@"[RRO diagnostics] dylib constructor entered");
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![appVersion() isEqualToString:@"1.43"]) {
            NSLog(@"[RRO diagnostics] Unsupported app version %@",appVersion());
            return;
        }
        startedAt=CACurrentMediaTime();
        record(@"Diagnostics loaded");
        NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
        [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){record(@"Launch finished");scheduleAttach();}];
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){record(@"App active");scheduleAttach();}];
        [nc addObserverForName:UIWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){scheduleAttach();}];
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){retryGeneration++;finishBenchmark(@"Recording stopped in background");record(@"App background");}];
        [nc addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){record([NSString stringWithFormat:@"Thermal: %s",thermalLabel()]);}];
        scheduleAttach();
    });
}
