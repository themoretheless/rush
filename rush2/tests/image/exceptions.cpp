// C++ in object files: exceptions through several functions, virtual functions, templates that
// both files define, names of types, objects made before main and removed after it. The same file
// is compiled twice, once with SECOND
#include <cstdio>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

struct Shape {
    virtual ~Shape() {}
    virtual double area() const = 0;
};
struct Circle : Shape {
    double r;
    Circle(double r) : r(r) {}
    double area() const override { return 3 * r * r; }
};
struct Box : Shape {
    double a;
    Box(double a) : a(a) {}
    double area() const override { return a * a; }
};
struct Guard {
    const char *name;
    ~Guard() { printf("left %s\n", name); }
};
template <class T> T total(const std::vector<T> &v) {
    T s{};
    for (auto &x : v) s += x;
    return s;
}
int deep(int x);
inline int common_counter() {
    static int n = 0;
    return ++n;
}

#ifdef SECOND
int deep(int x) {
    Guard g{"deep"};
    common_counter();
    if (x > 2) throw std::runtime_error("too large: " + std::to_string(total(std::vector<int>{x, x})));
    if (x < 0) throw x;
    return x;
}
#else
static std::map<std::string, int> counts = {{"a", 1}, {"b", 2}};
struct Early {
    Early() { counts["c"] = 3; }
    ~Early() { printf("gone\n"); }
} early;

__attribute__((noinline)) int middle(int x) {
    Guard g{"middle"};
    return deep(x) + 1;
}

int main() {
    std::vector<Shape *> v = {new Circle(1), new Box(2)};
    double s = 0;
    for (auto p : v) s += p->area();
    printf("%.1f %zu %d\n", s, counts.size(), total(std::vector<int>{1, 2, 3}));
    std::cout << "stream " << counts["b"] << std::endl;
    if (dynamic_cast<Box *>(v[1]) && !dynamic_cast<Box *>(v[0])) printf("cast\n");
    for (int x : {1, 5, -7}) {
        try {
            printf("%d\n", middle(x));
        } catch (const std::exception &e) {
            printf("caught %s\n", e.what());
        } catch (int e) {
            printf("caught %d\n", e);
        }
    }
    printf("%d\n", common_counter());
    return 6;
}
#endif
