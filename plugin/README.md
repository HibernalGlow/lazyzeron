# CodeBuddy Credits

Open a CodeBuddy conversation or a new chat in Zeron. The Credit menu above the message box shows catalog multipliers. It sits beside the heartbeat button when the Heartbeat plugin provides its composer slot. Select a model for the next turn, or choose the default before a new chat sends its first message. An unknown rate is never treated as free.

When enabled in **Settings → Plugins → CodeBuddy Credits**, the plugin monitors CodeBuddy's local logs (`~/.codebuddy/logs/`) and turn error events in both directions:

- **Free → Paid**: when `hy4.1-flash` / `hy4flash-free` hits a `429` frequency limit, it switches affected chats (and optionally the new-chat default) to `hy4.1-flash-paid` and shows the reset time.
- **Paid → Free**: when `hy4.1-flash-paid` hits credit exhaustion (`额度已用尽`) and free is not currently rate-limited, it switches back to free (and pauses free → paid for 30 minutes or until paid returns HTTP 200 to avoid ping-pong).
- **Reset Restore**: when the free-tier limit resets or returns HTTP 200, chats that were *auto-switched* by the plugin are restored to their original free model; manually selected paid chats are left untouched.

https://github.com/HibernalGlow/zeron-codebuddy-credits
