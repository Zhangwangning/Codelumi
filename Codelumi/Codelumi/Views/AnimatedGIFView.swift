//
//  AnimatedGIFView.swift
//  Codelumi
//
//  逐帧播放包内的 GIF（2026-11-25）。
//
//  为什么不直接用 `Image("xxx")`：SwiftUI 的 `Image` 只画 GIF 的**第一帧**，
//  静态图看着像"没动"。为什么不转成 mp4：这段录屏的编码 ffmpeg 解不出帧
//  （frame=0），转码无解。直接在设备上逐帧播，兼容性最稳。
//
//  2026-12-14：新增 `playOnce` / `startDelay` / `playToken`，给会员徽记用：
//  进入页面后稍等片刻播一次，停在最后一帧，重新进入页面再触发新的一次播放。
//

import SwiftUI
import ImageIO
import UIKit

struct AnimatedGIFView: UIViewRepresentable {
    let name: String
    /// 默认循环播放（教程图等旧用法）；true 时只播一遍并停在最后一帧。
    var playOnce: Bool = false
    /// 播放入口触发后的延迟秒数（仅 `playOnce` 生效）。
    var startDelay: TimeInterval = 0
    /// 每次外部希望重新播放一次时递增；只接受大于 0 的 token。
    var playToken: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        // 🔴 2026-11-25 开发者：深色模式下图片外圈冒白底。
        //    `UIImage.animatedImage` 拆调色板 GIF 时会把某些帧渲染成白，
        //    显式声明不透明标志、底色清空，交给上层卡片背景决定。
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false

        context.coordinator.configure(name: name, playOnce: playOnce)
        if playOnce {
            // 等 onAppear 的 token 到来再播，避免首次渲染就消耗掉唯一一次播放。
            view.image = context.coordinator.frames.first
        } else {
            view.image = context.coordinator.animatedImage
        }
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        guard playOnce else { return }
        context.coordinator.playIfNeeded(
            view: uiView,
            token: playToken,
            delay: startDelay
        )
    }

    static func dismantleUIView(_ uiView: UIImageView, coordinator: Coordinator) {
        coordinator.cancel()
        uiView.stopAnimating()
    }

    /// 🔴 必须实现：`UIViewRepresentable` 默认按 `UIImageView.intrinsicContentSize`
    ///    上报尺寸，也就是 GIF 的原始像素宽（675pt）—— 会把整个 ScrollView 撑出屏幕，
    ///    表现为整页文字左右被裁。这里只认 SwiftUI 给的宽度，高度固定。
    func sizeThatFits(_ proposal: ProposedViewSize,
                      uiView: UIImageView,
                      context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.bounds.width
        guard width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: proposal.height ?? 320)
    }

    final class Coordinator {
        private var loadedName: String?
        private var loadedPlayOnce = false
        private(set) var frames: [UIImage] = []
        private var duration: TimeInterval = 0
        private var lastToken: Int?
        private var workItem: DispatchWorkItem?

        private(set) var animatedImage: UIImage?

        func configure(name: String, playOnce: Bool) {
            guard loadedName != name || loadedPlayOnce != playOnce else { return }
            loadedName = name
            loadedPlayOnce = playOnce

            let loaded = AnimatedGIFView.loadFrames(named: name)
            frames = loaded.frames
            duration = loaded.duration

            if playOnce || frames.isEmpty {
                animatedImage = nil
            } else {
                animatedImage = UIImage.animatedImage(with: frames, duration: duration)
            }
        }

        func playIfNeeded(view: UIImageView, token: Int, delay: TimeInterval) {
            guard token > 0, lastToken != token else { return }
            lastToken = token
            workItem?.cancel()
            workItem = nil

            view.stopAnimating()
            view.image = frames.first
            guard !frames.isEmpty else { return }

            let play = { [weak self, weak view] in
                guard let self, let view else { return }
                view.animationImages = self.frames
                view.animationDuration = self.duration
                view.animationRepeatCount = 1
                // 动画结束后 UIImageView 会回到 image；先设为最后一帧，播完就停住。
                view.image = self.frames.last
                view.startAnimating()
            }

            if delay > 0 {
                let work = DispatchWorkItem(block: play)
                workItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            } else {
                play()
            }
        }

        func cancel() {
            workItem?.cancel()
            workItem = nil
        }
    }

    /// 把 GIF 拆成帧并计算总时长；帧延时读 GIF 元数据，缺省按 0.1 秒补。
    private static func loadFrames(named name: String) -> (frames: [UIImage], duration: TimeInterval) {
        let file: URL? = Bundle.main.url(forResource: name, withExtension: "gif")
            ?? Bundle.main.url(forResource: name, withExtension: "gif", subdirectory: "Tutorials")
        guard let url = file,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return ([], 0)
        }

        let count = CGImageSourceGetCount(source)
        var frames: [UIImage] = []
        var total: Double = 0
        for index in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: cg))

            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
                ?? 0.1
            total += max(delay, 0.02)
        }
        guard !frames.isEmpty else { return ([], 0) }
        return (frames, max(total, 0.03))
    }
}
