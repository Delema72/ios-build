#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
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
        return;
    }
    CGFloat x=window.safeAreaInsets.left+8,y=window.safeAreaInsets.top+8;
    CGFloat width=MIN(330,window.bounds.size.width-x-window.safeAreaInsets.right-8);
    if (width<180) return;
    [overlay removeFromSuperview]; [toggleButton removeFromSuperview]; [copyButton removeFromSuperview];
    overlay=nil;
    // UIKit controls are created independently of Metal, so the load marker
    // remains visible even if the ImGui renderer fails to initialize.
    toggleButton=makeButton(@"RRO loaded",CGRectMake(x,y,112,34));
    toggleButton.backgroundColor=[UIColor colorWithRed:0.1 green:0.45 blue:0.28 alpha:0.95];
    [toggleButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){
        if (!overlay) { record(@"HUD unavailable: Metal init failed"); return; }
        overlay.hidden=!overlay.hidden; overlay.paused=overlay.hidden;
        record(overlay.hidden?@"HUD hidden":@"HUD shown");
    }] forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:toggleButton];
    copyButton=makeButton(@"Copy log",CGRectMake(x+120,y,96,34));
    [copyButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){
        record(@"Log copied");
        NSString *header=[NSString stringWithFormat:@"RRO diagnostics | app %@\n",appVersion()];
        UIPasteboard.generalPasteboard.string=[header stringByAppendingString:[events componentsJoinedByString:@"\n"]];
    }] forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:copyButton];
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
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){retryGeneration++;record(@"App background");}];
        [nc addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){record([NSString stringWithFormat:@"Thermal: %s",thermalLabel()]);}];
        scheduleAttach();
    });
}
