# Heartbeat

Heartbeat periodically starts an agent check-in in a new Zeron chat. It asks the agent to read `HEARTBEAT.md` at the project root, report actionable findings, and stop without making changes. If there is no active project, the agent checks its current working context and reports when the file is unavailable.

Scheduled check-ins are off by default. Enable them in Settings → Plugins → Heartbeat and choose an interval from 15 to 360 minutes. You can also run **Heartbeat → Run heartbeat check-in now** from the menu. Zeron must be open on this device for the timer to run.
