use linq

readonly struct User { pub id: int, pub dept: str, pub score: int }
readonly struct DeptInfo { pub dept: str, pub budget: int }

struct AdultFilter { min_score: int }
impl Fn1<User, int> for AdultFilter {
    fn call(self, u: User) -> int {
        if u.score >= self.min_score { return 1 }
        return 0
    }
}

struct UserScore {}
impl Fn1<User, int> for UserScore {
    fn call(self, u: User) -> int { return u.score }
}

struct UserDept {}
impl Fn1<User, str> for UserDept {
    fn call(self, u: User) -> str { return u.dept }
}

struct DeptName {}
impl Fn1<DeptInfo, str> for DeptName {
    fn call(self, d: DeptInfo) -> str { return d.dept }
}

struct UserId {}
impl Fn1<User, int> for UserId {
    fn call(self, u: User) -> int { return u.id }
}

struct SumUserScore {}
impl Fn2<int, User, int> for SumUserScore {
    fn call(self, acc: int, u: User) -> int { return acc + u.score }
}

struct IsEven {}
impl Fn1<int, int> for IsEven {
    fn call(self, x: int) -> int {
        if x % 2 == 0 { return 1 }
        return 0
    }
}

struct DoubleInt {}
impl Fn1<int, int> for DoubleInt {
    fn call(self, x: int) -> int { return x * 2 }
}

struct ExpandPair {}
impl FnMany<int, int> for ExpandPair {
    fn expand(self, x: int) -> Vec<int> {
        mut v = vec_new(0)
        v.push(x)
        v.push(x * 10)
        return v
    }
}

struct LessThan4 {}
impl Fn1<int, int> for LessThan4 {
    fn call(self, x: int) -> int {
        if x < 4 { return 1 }
        return 0
    }
}

struct SumAcc {}
impl Fn2<int, int, int> for SumAcc {
    fn call(self, acc: int, x: int) -> int { return acc + x }
}

fn run_tests() -> int {
    // 1. range_vec, repeat_vec, where_vec, select, select_many, reverse, pipe chain
    let nums = range_vec(1, 6) // [1, 2, 3, 4, 5, 6] -> wait 1..6: count=6 => [1,2,3,4,5,6]
    let pipe_sum = nums
        | where_vec(IsEven {})
        | select(DoubleInt {}, 0)
        | reverse()
        | sum_int()
    // evens: 2,4,6 -> doubled: 4,8,12 -> sum = 24
    if pipe_sum != 24 { return 1 }

    let flat = range_vec(1, 3) | select_many(ExpandPair {}, 0)
    // [1, 10, 2, 20, 3, 30]
    if flat.len() != 6 || sum_int(flat) != 66 { return 2 }

    let rep = repeat_vec(7, 4)
    if rep.len() != 4 || sum_int(rep) != 28 { return 3 }

    // 2. first, first_where, last, single, element_at, any/all/count/contains/sequence_equal
    if first(nums).unwrap_or(-1) != 1 { return 4 }
    if last(nums).unwrap_or(-1) != 6 { return 5 }
    if first_where(nums, IsEven {}).unwrap_or(-1) != 2 { return 6 }
    if single(nums).is_some() != 0 { return 7 }
    if single(range_vec(42, 1)).unwrap_or(0) != 42 { return 8 }
    if element_at(nums, 4).unwrap_or(-1) != 5 { return 9 }
    if element_at(nums, 99).is_some() != 0 { return 10 }
    if any_vec(nums) != 1 || any_vec(range_vec(0, 0)) != 0 { return 11 }
    if any_where(nums, IsEven {}) != 1 || all_where(nums, IsEven {}) != 0 { return 12 }
    if count_vec(nums) != 6 || count_where(nums, IsEven {}) != 3 { return 13 }
    if contains_vec(nums, 4) != 1 || contains_vec(nums, 99) != 0 { return 14 }

    // 3. take, skip, take_last, skip_last, take_while, skip_while, concat_vec, append, prepend
    let p1 = nums | skip(1) | take(3) // [2, 3, 4]
    let p2 = nums | skip_last(2) | take_last(3) // [2, 3, 4]
    if sequence_equal(p1, p2) != 1 { return 15 }
    if sum_int(take_while(nums, LessThan4 {})) != 6 { return 16 }  // 1+2+3
    if sum_int(skip_while(nums, LessThan4 {})) != 15 { return 17 } // 4+5+6

    let ext = range_vec(2, 2) | prepend(1) | append(4) | concat_vec(range_vec(5, 1))
    if ext.len() != 5 || sum_int(ext) != 15 { return 18 }

    // 4. chunk, zip, index
    let chunks = range_vec(1, 5) | chunk(2)
    if chunks.len() != 3 || chunks.get(0).len() != 2 || chunks.get(2).len() != 1 { return 19 }
    if chunks.get(1).get(1) != 4 { return 20 }
    mut chk_sum = 0
    for ch_val in chunks.get(0) { chk_sum += ch_val }
    if chk_sum != 3 { return 21 }

    let zipped = zip(range_vec(1, 3), range_vec(10, 2))
    if zipped.len() != 2 || zipped.get(1).left != 2 || zipped.get(1).right != 11 { return 22 }

    let idxed = range_vec(50, 3) | index()
    if idxed.len() != 3 || idxed.get(2).index != 2 || idxed.get(2).item != 52 { return 23 }

    // 5. distinct, distinct_by, union_vec, intersect, except, to_set
    mut dup = vec_new(0)
    dup.push(3); dup.push(1); dup.push(3); dup.push(2); dup.push(1)
    let uniq = distinct(dup)
    if uniq.len() != 3 || uniq.get(0) != 3 || uniq.get(2) != 2 { return 24 }

    let s_a = range_vec(1, 3) // [1,2,3]
    let s_b = range_vec(2, 3) // [2,3,4]
    if sum_int(union_vec(s_a, s_b)) != 10 { return 25 }
    if sum_int(intersect(s_a, s_b)) != 5 { return 26 }
    if sum_int(except(s_a, s_b)) != 1 { return 27 }
    if to_set(dup).len() != 3 { return 28 }

    // 6. aggregate, min/max, float stats
    if aggregate(range_vec(1, 4), 10, SumAcc {}) != 20 { return 29 }
    if min_int(nums).unwrap_or(0) != 1 || max_int(nums).unwrap_or(0) != 6 { return 30 }

    mut fv = vec_new(0.0)
    fv.push(1.5); fv.push(2.5); fv.push(5.0)
    if sum_float(fv) < 8.99 || sum_float(fv) > 9.01 { return 31 }
    if avg_float(fv) < 2.99 || avg_float(fv) > 3.01 { return 32 }
    if min_float(fv).unwrap_or(0.0) > 1.51 || max_float(fv).unwrap_or(0.0) < 4.99 { return 33 }

    // 7. Struct LINQ: where_vec, distinct_by, order_by_int, order_by_int_desc, sum_by_int, min_by_int, max_by_int
    mut users = vec_new(User { id: 0, dept: "", score: 0 })
    users.push(User { id: 1, dept: "eng", score: 80 })
    users.push(User { id: 2, dept: "ops", score: 50 })
    users.push(User { id: 3, dept: "eng", score: 95 })
    users.push(User { id: 4, dept: "hr",  score: 70 })

    let top = users | where_vec(AdultFilter { min_score: 70 }) | order_by_int_desc(UserScore {})
    if top.len() != 3 || top.get(0).id != 3 || top.get(2).id != 4 { return 34 }

    let asc = users | order_by_int(UserScore {})
    if asc.get(0).id != 2 || asc.get(3).id != 3 { return 35 }

    let by_dept = users | distinct_by(UserDept {}, "")
    if by_dept.len() != 3 || by_dept.get(0).id != 1 || by_dept.get(1).id != 2 || by_dept.get(2).id != 4 { return 36 }

    if sum_by_int(users, UserScore {}) != 295 { return 37 }
    if min_by_int(users, UserScore {}).unwrap_or(User { id: 0, dept: "", score: 0 }).id != 2 { return 38 }
    if max_by_int(users, UserScore {}).unwrap_or(User { id: 0, dept: "", score: 0 }).id != 3 { return 39 }

    // 8. .NET 9–11: group_by, count_by, aggregate_by
    let groups = users | group_by(UserDept {}, "")
    if groups.len() != 3 || !str_eq(groups.get(0).key, "eng") || groups.get(0).len() != 2 { return 40 }
    if groups.get(0).get(1).id != 3 { return 41 }
    mut g0_sum = 0
    for u in groups.get(0) { g0_sum += u.score }
    if g0_sum != 175 { return 42 }

    let counts = users | count_by(UserDept {}, "")
    if counts.len() != 3 || counts.get(0).count != 2 || counts.get(1).count != 1 { return 43 }

    let aggs = users | aggregate_by(UserDept {}, 0, SumUserScore {}, "")
    if aggs.len() != 3 || aggs.get(0).value != 175 || aggs.get(2).value != 70 { return 44 }

    // 9. join, left_join, right_join (.NET 10)
    mut depts = vec_new(DeptInfo { dept: "", budget: 0 })
    depts.push(DeptInfo { dept: "eng", budget: 500 })
    depts.push(DeptInfo { dept: "sec", budget: 200 })

    let ij = join(users, depts, UserDept {}, DeptName {}, "")
    if ij.len() != 2 || ij.get(0).left.id != 1 || ij.get(1).left.id != 3 || ij.get(0).right.budget != 500 { return 45 }

    let lj = left_join(users, depts, UserDept {}, DeptName {}, "")
    if lj.len() != 4 { return 46 }
    if lj.get(0).right.is_some() != 1 || lj.get(1).right.is_some() != 0 { return 47 }

    let rj = right_join(users, depts, UserDept {}, DeptName {}, "")
    if rj.len() != 3 { return 48 }
    if rj.get(0).left.is_some() != 1 || rj.get(2).left.is_some() != 0 { return 49 }
    if !str_eq(rj.get(2).right.dept, "sec") { return 50 }

    // 10. Zero-cost lambdas: non-capturing, capturing, binary, block-body, direct .call
    let f_direct = (x: int) => x + 1
    if f_direct.call(41) != 42 { return 51 }

    let lam_pipe = nums
        | where_vec((x: int) => x % 2 == 0)
        | select((x: int) => x * 2, 0)
        | sum_int()
    if lam_pipe != 24 { return 52 }

    let min_s = 70
    let lam_top = users
        | where_vec((u: User) => u.score >= min_s)
        | order_by_int_desc((u: User) => u.score)
    if lam_top.len() != 3 || lam_top.get(0).id != 3 || lam_top.get(2).id != 4 { return 53 }

    if aggregate(nums, 0, (acc: int, x: int) => acc + x) != 21 { return 54 }

    let lam_aggs = users | aggregate_by((u: User) => u.dept, 0, (acc: int, u: User) => acc + u.score, "")
    if lam_aggs.len() != 3 || lam_aggs.get(0).value != 175 || lam_aggs.get(2).value != 70 { return 55 }

    let lam_blk = range_vec(1, 5)
        | select((x: int) => {
            if x > 3 { return x * 10 }
            return x
        }, 0)
        | sum_int()
    // [1, 2, 3, 40, 50] => sum = 96
    if lam_blk != 96 { return 56 }

    let lam_join = join(users, depts, (u: User) => u.dept, (d: DeptInfo) => d.dept, "")
    if lam_join.len() != 2 || lam_join.get(0).right.budget != 500 { return 57 }

    let f_bias = 1.5
    let lam_flt = fv | select((v: float) => v + f_bias, 0.0) | sum_float()
    if lam_flt < 13.49 || lam_flt > 13.51 { return 58 }

    return 1337
}

run_tests()
