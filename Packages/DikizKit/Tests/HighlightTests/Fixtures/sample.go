package main

import "fmt"

// Shape has an area.
type Shape interface{ Area() float64 }

type Rect struct{ W, H float64 }

func (r Rect) Area() float64 { return r.W * r.H }

func main() {
	shapes := []Shape{Rect{2, 3}}
	for _, s := range shapes {
		fmt.Printf("%.1f\n", s.Area())
	}
}
