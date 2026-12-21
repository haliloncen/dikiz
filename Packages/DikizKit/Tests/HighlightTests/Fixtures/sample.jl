"""Synthetic Julia."""
function newton(f, df, x0; tol=1e-8)
    x = x0
    while abs(f(x)) > tol
        x -= f(x) / df(x)
    end
    return x
end

println(newton(x -> x^2 - 2, x -> 2x, 1.0))
