#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#include "imgui.h"
#include "imgui_impl_metal.h"
@interface RROView : MTKView <MTKViewDelegate>
@end
@implementation RROView {
 id<MTLCommandQueue> queue;
 ImGuiContext *ctx;
 CFTimeInterval last;
}
- (instancetype)initWithFrame:(CGRect)frame {
 if (!(self=[super initWithFrame:frame device:MTLCreateSystemDefaultDevice()])) return nil;
 if (!self.device) return nil;
 self.opaque=NO; self.backgroundColor=UIColor.clearColor;
 self.clearColor=MTLClearColorMake(0,0,0,0); self.preferredFramesPerSecond=60;
 queue=[self.device newCommandQueue]; ctx=ImGui::CreateContext();
 ImGui::SetCurrentContext(ctx); ImGui::GetIO().IniFilename=nullptr; ImGui::StyleColorsDark(); ImGui_ImplMetal_Init(self.device);
 self.delegate=self; return self;
}
- (void)mtkView:(MTKView*)view drawableSizeWillChange:(CGSize)size {}
- (void)drawInMTKView:(MTKView*)view {
 ImGui::SetCurrentContext(ctx);
 auto pass=view.currentRenderPassDescriptor; auto drawable=view.currentDrawable;
 if (!pass || !drawable || view.bounds.size.width<=0 || view.bounds.size.height<=0) return;
 auto &io=ImGui::GetIO(); io.DisplaySize=ImVec2(view.bounds.size.width,view.bounds.size.height);
 io.DisplayFramebufferScale=ImVec2(view.drawableSize.width/view.bounds.size.width,view.drawableSize.height/view.bounds.size.height);
 auto now=CACurrentMediaTime(); io.DeltaTime=last? MAX(0.0001,now-last):1.0/60; last=now;
 ImGui_ImplMetal_NewFrame(pass); ImGui::NewFrame();
 ImGui::SetNextWindowPos(ImVec2(8,8),ImGuiCond_Always);
 ImGui::SetNextWindowSize(ImVec2(210,90),ImGuiCond_Always);
 ImGui::Begin("RRO Base",nullptr,ImGuiWindowFlags_NoResize|ImGuiWindowFlags_NoMove|ImGuiWindowFlags_NoCollapse);
 ImGui::Text("Overlay FPS: %.1f",io.Framerate); ImGui::Text("Frame: %.2f ms",1000.0f/io.Framerate); ImGui::End();
 ImGui::Render(); auto cmd=[queue commandBuffer]; auto enc=[cmd renderCommandEncoderWithDescriptor:pass];
 ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(),cmd,enc); [enc endEncoding]; [cmd presentDrawable:drawable]; [cmd commit];
}
- (void)dealloc { if(ctx){ ImGui::SetCurrentContext(ctx); ImGui_ImplMetal_Shutdown(); ImGui::DestroyContext(ctx); } }
@end
static RROView *overlay;
static UIButton *button;
static void attachOverlay() {
 UIWindow *window=nil;
 for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
 if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState!=UISceneActivationStateForegroundActive) continue;
 for (UIWindow *w in ((UIWindowScene*)scene).windows) if(w.isKeyWindow) {window=w;break;}
 }
 if(!window || overlay.superview==window) return;
 [overlay removeFromSuperview]; [button removeFromSuperview]; overlay=[[RROView alloc] initWithFrame:CGRectMake(12,45,226,106)];
 if(!overlay) return;
 overlay.userInteractionEnabled=NO; [window addSubview:overlay];
 button=[UIButton buttonWithType:UIButtonTypeSystem]; button.frame=CGRectMake(12,155,65,35); [button setTitle:@"RRO" forState:UIControlStateNormal]; button.backgroundColor=[UIColor colorWithWhite:0 alpha:0.7]; button.layer.cornerRadius=8;
 [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){overlay.hidden=!overlay.hidden; overlay.paused=overlay.hidden;}] forControlEvents:UIControlEventTouchUpInside]; [window addSubview:button];
}
__attribute__((constructor)) static void start() { dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){attachOverlay();}]; attachOverlay(); }); }
