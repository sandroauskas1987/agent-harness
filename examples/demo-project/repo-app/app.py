"""my-app: минимальное приложение для демо обвязки."""


def greet(name: str) -> str:
    return f"Привет, {name}!"


if __name__ == "__main__":
    print(greet("мир"))
