# Message Fork

Continue a conversation in a regular Zeron New Chat draft. Review or edit the prompt, then send it when you are ready. The original conversation can continue running. The plugin never creates a side chat or sends a message.

## Choose where to continue

- Hover over a completed user or assistant message and click the branch icon. The attached history ends with that message.
- In the right panel, choose **Continue in New Chat** (the chat with a plus sign). The built-in Fork action above it still creates a side chat.
- You can also right-click a chat in the left sidebar and choose **Continue in New Chat**. This opens that chat to load its messages. The File menu command uses the current chat.

The panel and menu actions include an unfinished reply up to the visible text available when captured. A note in the file marks a partial reply. If there is no reply text yet, the snapshot ends at the last available text message. Later output stays in the original chat.

## Draft and file handling

The plugin checks for an existing New Chat draft before writing a file and again before attaching it. It preserves existing text, attachments and selections. It runs the native **New Chat** command to open and focus the draft automatically. If the command is unavailable, it uses Zeron’s home navigation. If Zeron still shows the source chat, use **New Chat** to retrieve the saved draft.

The draft contains one short prompt and a file named `context.md`. The file points to `.zeron-message-forks-<random-id>.md` in the original chat’s working directory on its device. Use the same device for the new chat. The plugin reads the file back to verify its contents and stages the attachment before navigating.

**Privacy** — The Markdown contains conversation text. Hidden files can still appear in Git or sync tools. Check the file before sharing a workspace and remove it when no longer needed. A failed write or interrupted handoff can leave a file there. Keep the file available until the receiving chat has read it.

## Scope and compatibility

The attachment contains the loaded user and assistant text, with role headings. Up to 480,000 UTF-8 bytes of recent history are retained. Older text may be clipped. Original attachments, tools, hidden reasoning and native chat history are excluded.

This version uses Zeron’s internal workspace actions and composer draft state. Compatibility may change with Zeron updates. Native branching is tracked in [zeronsh/zeron#1941](https://github.com/zeronsh/zeron/issues/1941).

Permissions include `ui.add` for controls, `sessions.read` and `messages.read` for context, `files.read` for workspace access, `compose` for the draft and `navigate` for opening chats. The plugin does not request `messages.send`.
