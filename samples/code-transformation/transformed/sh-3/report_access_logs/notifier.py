from abc import ABC, abstractmethod


class Notifier(ABC):
    """Interface for report notifications."""

    @abstractmethod
    def notify(self, subject: str, message: str, attachment_path: str | None = None) -> None:
        """Send a notification."""

class NoOpNotifier(Notifier):
    """Default notifier that does nothing."""

    def notify(self, subject: str, message: str, attachment_path: str | None = None) -> None:
        pass

class EmailNotifier(Notifier):
    """Example notifier that could send an email."""
    
    def __init__(self, recipient: str):
        self.recipient = recipient

    def notify(self, subject: str, message: str, attachment_path: str | None = None) -> None:
        # In a real implementation, this would use smtplib
        print(f"Sending email to {self.recipient}: {subject}")
        print(f"Body:\n{message}")
        if attachment_path:
            print(f"Attachment: {attachment_path}")
