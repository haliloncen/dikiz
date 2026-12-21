package com.example

data class Point(val x: Int, val y: Int) {
    operator fun plus(o: Point) = Point(x + o.x, y + o.y)
}

fun main() {
    val p = Point(1, 2) + Point(3, 4)
    println("p = $p")
}
