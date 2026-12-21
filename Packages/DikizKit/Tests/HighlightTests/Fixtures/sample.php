<?php
// Synthetic PHP.
namespace App;

final class Cart {
    private array $items = [];

    public function add(string $sku, int $qty = 1): void {
        $this->items[$sku] = ($this->items[$sku] ?? 0) + $qty;
    }
}

$cart = new Cart();
$cart->add('sku-1');
echo "done\n";
