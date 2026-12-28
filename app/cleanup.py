"""Deletes completed tasks. Kubernetes runs this on a schedule: python -m app.cleanup"""

from app.storage import tasks_from_env

if __name__ == "__main__":
    print(f"Removed {tasks_from_env().remove_done()} completed tasks")
