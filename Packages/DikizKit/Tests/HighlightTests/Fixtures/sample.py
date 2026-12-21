"""Synthetic Python module."""
from dataclasses import dataclass, field


@dataclass
class Item:
    name: str
    price: float = 0.0
    tags: list[str] = field(default_factory=list)


def total(items: list[Item], tax: float = 0.18) -> float:
    # Sum with tax.
    return sum(i.price for i in items) * (1 + tax)


if __name__ == "__main__":
    print(f"{total([Item('a', 1.5)]):.2f}")
