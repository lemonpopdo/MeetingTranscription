import AVFoundation
import Accelerate

// MARK: - Protocol

/// 音频预处理协议
/// 负责将原始音频数据转换为模型可接受的格式
protocol AudioPreprocessorProtocol {
    /// 将 AVAudioPCMBuffer 转换为模型可接受的 AudioChunk
    /// - Parameters:
    ///   - buffer: 原始音频 PCM 缓冲区
    ///   - startTime: 该缓冲区在录音中的起始时间
    /// - Returns: 归一化并重采样后的 AudioChunk
    func processBuffer(_ buffer: AVAudioPCMBuffer, startTime: TimeInterval) -> AudioChunk
    
    /// 将完整音频文件分割为 30 秒片段（带 2 秒重叠）
    /// - Parameter url: 音频文件路径
    /// - Returns: AudioChunk 数组
    func splitAudioFile(at url: URL) async throws -> [AudioChunk]
    
    /// 重采样到指定采样率（单声道）
    /// - Parameters:
    ///   - buffer: 原始音频缓冲区
    ///   - sampleRate: 目标采样率（默认 16000）
    /// - Returns: 重采样后的音频缓冲区
    func resample(_ buffer: AVAudioPCMBuffer, to sampleRate: Int) -> AVAudioPCMBuffer?
}

// MARK: - Implementation

/// 音频预处理器实现
/// 使用 Apple Accelerate 框架进行高效音频重采样和归一化
final class AudioPreprocessor: AudioPreprocessorProtocol {
    
    /// 目标采样率：16kHz（Gemma 4 要求）
    static let targetSampleRate: Int = 16000
    
    /// 分片窗口大小：30 秒
    static let chunkWindowSeconds: TimeInterval = 30.0
    
    /// 分片重叠大小：2 秒
    static let chunkOverlapSeconds: TimeInterval = 2.0
    
    // MARK: - processBuffer
    
    func processBuffer(_ buffer: AVAudioPCMBuffer, startTime: TimeInterval) -> AudioChunk {
        // 1. 重采样到 16kHz 单声道
        let resampledBuffer: AVAudioPCMBuffer
        if let resampled = resample(buffer, to: Self.targetSampleRate) {
            resampledBuffer = resampled
        } else {
            // 如果重采样失败，使用原始 buffer
            resampledBuffer = buffer
        }
        
        // 2. 提取样本数据并归一化到 [-1, 1]
        let samples = extractAndNormalizeSamples(from: resampledBuffer)
        
        // 3. 计算持续时长
        let duration = Double(samples.count) / Double(Self.targetSampleRate)
        
        return AudioChunk(
            samples: samples,
            sampleRate: Self.targetSampleRate,
            startTime: startTime,
            duration: duration
        )
    }
    
    // MARK: - splitAudioFile
    
    func splitAudioFile(at url: URL) async throws -> [AudioChunk] {
        // 读取音频文件
        let audioFile = try AVAudioFile(forReading: url)
        
        let fileFormat = audioFile.processingFormat
        let fileSampleRate = fileFormat.sampleRate
        let totalFrames = AVAudioFrameCount(audioFile.length)
        
        guard totalFrames > 0 else {
            return []
        }
        
        // 计算分片参数（基于文件原始采样率）
        let windowFrames = AVAudioFrameCount(Self.chunkWindowSeconds * fileSampleRate)
        let overlapFrames = AVAudioFrameCount(Self.chunkOverlapSeconds * fileSampleRate)
        let stepFrames = windowFrames - overlapFrames  // 每次前进的帧数
        
        var chunks: [AudioChunk] = []
        var currentFrame: AVAudioFramePosition = 0
        
        while currentFrame < Int64(totalFrames) {
            // 计算本次读取的帧数
            let remainingFrames = Int64(totalFrames) - currentFrame
            let framesToRead = AVAudioFrameCount(min(Int64(windowFrames), remainingFrames))
            
            guard framesToRead > 0 else { break }
            
            // 创建缓冲区并读取数据
            guard let readBuffer = AVAudioPCMBuffer(
                pcmFormat: fileFormat,
                frameCapacity: framesToRead
            ) else {
                break
            }
            
            audioFile.framePosition = currentFrame
            try audioFile.read(into: readBuffer, frameCount: framesToRead)
            
            // 重采样到 16kHz 单声道
            let resampledBuffer: AVAudioPCMBuffer
            if Int(fileSampleRate) != Self.targetSampleRate || fileFormat.channelCount != 1 {
                if let resampled = resample(readBuffer, to: Self.targetSampleRate) {
                    resampledBuffer = resampled
                } else {
                    resampledBuffer = readBuffer
                }
            } else {
                resampledBuffer = readBuffer
            }
            
            // 提取并归一化样本
            let samples = extractAndNormalizeSamples(from: resampledBuffer)
            
            // 计算时间信息
            let startTime = Double(currentFrame) / fileSampleRate
            let duration = Double(samples.count) / Double(Self.targetSampleRate)
            
            let chunk = AudioChunk(
                samples: samples,
                sampleRate: Self.targetSampleRate,
                startTime: startTime,
                duration: duration
            )
            chunks.append(chunk)
            
            // 前进到下一个窗口位置
            currentFrame += Int64(stepFrames)
        }
        
        return chunks
    }
    
    // MARK: - resample
    
    func resample(_ buffer: AVAudioPCMBuffer, to sampleRate: Int) -> AVAudioPCMBuffer? {
        let sourceFormat = buffer.format
        let sourceSampleRate = sourceFormat.sampleRate
        let sourceFrameCount = buffer.frameLength
        
        // 如果已经是目标格式（16kHz 单声道），直接返回
        if Int(sourceSampleRate) == sampleRate && sourceFormat.channelCount == 1 {
            return buffer
        }
        
        // 创建目标格式：单声道，指定采样率，Float32
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        ) else {
            return nil
        }
        
        // 计算目标帧数
        let ratio = Double(sampleRate) / sourceSampleRate
        let targetFrameCount = AVAudioFrameCount(Double(sourceFrameCount) * ratio)
        
        guard targetFrameCount > 0 else { return nil }
        
        // 创建目标缓冲区
        guard let targetBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: targetFrameCount
        ) else {
            return nil
        }
        
        // 先将多声道混合为单声道
        let monoSamples = mixToMono(buffer: buffer)
        
        guard !monoSamples.isEmpty else { return nil }
        
        // 使用 Accelerate 框架进行重采样
        let resampledSamples = resampleUsingAccelerate(
            samples: monoSamples,
            fromSampleRate: sourceSampleRate,
            toSampleRate: Double(sampleRate)
        )
        
        guard !resampledSamples.isEmpty else { return nil }
        
        // 将重采样后的数据写入目标缓冲区
        let framesToCopy = min(Int(targetFrameCount), resampledSamples.count)
        guard let channelData = targetBuffer.floatChannelData else { return nil }
        
        resampledSamples.withUnsafeBufferPointer { srcPtr in
            guard let baseAddress = srcPtr.baseAddress else { return }
            channelData[0].initialize(from: baseAddress, count: framesToCopy)
        }
        targetBuffer.frameLength = AVAudioFrameCount(framesToCopy)
        
        return targetBuffer
    }
    
    // MARK: - Private Helpers
    
    /// 将多声道音频混合为单声道
    private func mixToMono(buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channelData = buffer.floatChannelData else { return [] }
        
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        
        guard frameCount > 0, channelCount > 0 else { return [] }
        
        if channelCount == 1 {
            // 已经是单声道，直接复制
            return Array(UnsafeBufferPointer(start: channelData[0], count: frameCount))
        }
        
        // 多声道混合：取所有声道的平均值
        var monoSamples = [Float](repeating: 0, count: frameCount)
        let scale = 1.0 / Float(channelCount)
        
        for channel in 0..<channelCount {
            // 使用 vDSP 加速：monoSamples += channelData[channel] * scale
            vDSP_vsma(
                channelData[channel], 1,
                [scale],
                monoSamples, 1,
                &monoSamples, 1,
                vDSP_Length(frameCount)
            )
        }
        
        return monoSamples
    }
    
    /// 使用 Accelerate 框架进行线性插值重采样
    private func resampleUsingAccelerate(
        samples: [Float],
        fromSampleRate: Double,
        toSampleRate: Double
    ) -> [Float] {
        let inputCount = samples.count
        guard inputCount > 0 else { return [] }
        
        // 如果采样率相同，直接返回
        if abs(fromSampleRate - toSampleRate) < 1.0 {
            return samples
        }
        
        let ratio = toSampleRate / fromSampleRate
        let outputCount = Int(Double(inputCount) * ratio)
        
        guard outputCount > 0 else { return [] }
        
        var outputSamples = [Float](repeating: 0, count: outputCount)
        
        // 使用 vDSP_vgenp 进行线性插值重采样
        // 生成输出索引对应的输入位置
        var inputIndices = [Float](repeating: 0, count: outputCount)
        var start: Float = 0
        var step = Float(inputCount - 1) / Float(outputCount - 1)
        
        if outputCount == 1 {
            inputIndices[0] = 0
        } else {
            vDSP_vramp(&start, &step, &inputIndices, 1, vDSP_Length(outputCount))
        }
        
        // 使用 vDSP_vlint 进行线性插值
        samples.withUnsafeBufferPointer { srcPtr in
            guard let baseAddress = srcPtr.baseAddress else { return }
            vDSP_vlint(
                baseAddress,
                inputIndices, 1,
                &outputSamples, 1,
                vDSP_Length(outputCount),
                vDSP_Length(inputCount)
            )
        }
        
        return outputSamples
    }
    
    /// 从 AVAudioPCMBuffer 提取样本数据并归一化到 [-1, 1]
    private func extractAndNormalizeSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channelData = buffer.floatChannelData else { return [] }
        
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return [] }
        
        // 提取第一个声道的数据（应该已经是单声道）
        var samples = Array(UnsafeBufferPointer(start: channelData[0], count: frameCount))
        
        // 归一化到 [-1, 1]
        // 找到绝对值最大值
        var maxAbsValue: Float = 0
        vDSP_maxmgv(samples, 1, &maxAbsValue, vDSP_Length(frameCount))
        
        // 如果最大值超过 1.0，进行归一化
        if maxAbsValue > 1.0 {
            var scale = 1.0 / maxAbsValue
            vDSP_vsmul(samples, 1, &scale, &samples, 1, vDSP_Length(frameCount))
        }
        
        // 确保所有值都在 [-1, 1] 范围内（clamp）
        var lowerBound: Float = -1.0
        var upperBound: Float = 1.0
        vDSP_vclip(samples, 1, &lowerBound, &upperBound, &samples, 1, vDSP_Length(frameCount))
        
        return samples
    }
}
