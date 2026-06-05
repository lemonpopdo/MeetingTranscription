import Foundation

/// Prompt 模板（遵循 Gemma 4 官方格式）
enum PromptTemplates {
    /// ASR 转录 Prompt
    static func asrPrompt(language: TranscriptionLanguage) -> String {
        """
        Transcribe the following speech segment in \(language.rawValue) into \(language.rawValue) text.
        
        Follow these specific instructions for formatting the answer:
        * Only output the transcription, with no newlines.
        * When transcribing numbers, write the digits.
        * Identify different speakers and prefix their speech with [Speaker 1], [Speaker 2], etc.
        * Include timestamps in format [MM:SS] at the beginning of each speaker's turn.
        """
    }

    /// 会议总结 Prompt
    static func summaryPrompt(text: String, language: TranscriptionLanguage) -> String {
        """
        You are a meeting summarization assistant. Analyze the following meeting transcript and generate a structured summary.
        
        Output the summary in \(language.rawValue) using the following JSON format:
        {
            "overview": "A 2-3 sentence overview of the meeting",
            "keyPoints": ["point 1", "point 2", ...],
            "actionItems": [{"description": "...", "assignee": "...", "deadline": "..."}],
            "conclusions": ["conclusion 1", "conclusion 2", ...]
        }
        
        Meeting Transcript:
        \(text)
        """
    }
}
