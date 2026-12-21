#include <iostream>
#include <vector>

template <typename T>
class Stack {
public:
    void push(const T& v) { data_.push_back(v); }
    bool empty() const noexcept { return data_.empty(); }
private:
    std::vector<T> data_;
};

int main() {
    Stack<int> s;
    s.push(42);
    std::cout << "empty: " << std::boolalpha << s.empty() << '\n';
}
