/// Message format options for AI context building.
///
/// [standard] — OpenAI-style multi-message array (`messages:`).
/// [vicuna] — Single prompt using `SYSTEM: / USER: / ASSISTANT:` markers.
/// [apache] — OpenChat "GPT4 Correct" format; single prompt with
///   `GPT4 Correct User: ... <|end_of_turn|>` markers.
/// [chatML] — ChatML format; single prompt with `<|im_start|>` / `<|im_end|>`.
/// [gemma3] — Gemma 3 format; single prompt with
///   `<start_of_turn>` / `<end_of_turn>` markers.
/// [gemma4] — Gemma 4 format; single prompt with `<|turn>` / `<turn|>` markers.
enum MessageFormat { standard, vicuna, apache, chatML, gemma3, gemma4 }
