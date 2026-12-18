#include "CPrismOptimizer.h"

#include "Highs.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <set>
#include <utility>
#include <vector>

namespace {

constexpr double kProofTolerance = 1e-6;
constexpr std::array<int, 4> kRowDelta = {-1, 1, 0, 0};
constexpr std::array<int, 4> kColumnDelta = {0, 0, -1, 1};

struct Cancelled {};

struct Cancellation {
    PrismOptimizerCancelCallback callback;
    void *context;
    bool interrupted = false;

    bool check() {
        interrupted = interrupted || (callback && callback(context) != 0);
        return interrupted;
    }

    void poll() {
        if (check()) throw Cancelled{};
    }
};

struct Edge {
    int source;
    int destination;
    uint8_t direction;
    std::vector<int> painted;
};

struct Graph {
    int width;
    int height;
    int start;
    int openCount = 0;
    std::vector<uint8_t> open;
    std::vector<uint8_t> initiallyPainted;
    int remainingCount = 0;
    std::vector<int> nodes;
    std::vector<Edge> edges;
    std::vector<std::vector<int>> outgoing;
    std::vector<std::vector<int>> incoming;
    std::vector<std::vector<int>> requirements;
    std::vector<size_t> independent;
};

PrismOptimizerResult failure(PrismOptimizerStatus status) {
    return {status, -1, 0, -1};
}

Graph makeGraph(int width, int height, const uint8_t *open, int start,
                const uint8_t *initiallyPainted,
                Cancellation &cancellation) {
    Graph graph{};
    graph.width = width;
    graph.height = height;
    graph.start = start;
    graph.open.assign(open, open + width * height);
    graph.openCount = static_cast<int>(std::count(graph.open.begin(), graph.open.end(), 1));
    graph.initiallyPainted.assign(width * height, 0);
    if (initiallyPainted)
        std::copy(initiallyPainted, initiallyPainted + width * height, graph.initiallyPainted.begin());
    else
        graph.initiallyPainted[start] = 1;
    graph.remainingCount = graph.openCount - static_cast<int>(
        std::count(graph.initiallyPainted.begin(), graph.initiallyPainted.end(), 1));
    graph.nodes.push_back(start);
    std::vector<int> index(width * height, -1);
    index[start] = 0;

    // Only wall-stop positions (and the supplied start) are movement states.
    for (size_t source = 0; source < graph.nodes.size(); ++source) {
        cancellation.poll();
        const int sourceCell = graph.nodes[source];
        for (uint8_t direction = 0; direction < 4; ++direction) {
            int row = sourceCell / width;
            int column = sourceCell % width;
            std::vector<int> painted;
            while (true) {
                const int nextRow = row + kRowDelta[direction];
                const int nextColumn = column + kColumnDelta[direction];
                if (nextRow < 0 || nextRow >= height || nextColumn < 0 || nextColumn >= width)
                    break;
                const int nextCell = nextRow * width + nextColumn;
                if (!graph.open[nextCell]) break;
                row = nextRow;
                column = nextColumn;
                painted.push_back(nextCell);
            }
            if (painted.empty()) continue;
            const int destination = painted.back();
            if (index[destination] < 0) {
                index[destination] = static_cast<int>(graph.nodes.size());
                graph.nodes.push_back(destination);
            }
            graph.edges.push_back({static_cast<int>(source), index[destination], direction,
                                   std::move(painted)});
        }
    }

    graph.outgoing.resize(graph.nodes.size());
    graph.incoming.resize(graph.nodes.size());
    std::vector<std::vector<int>> coveringEdges(width * height);
    for (size_t edge = 0; edge < graph.edges.size(); ++edge) {
        const auto &value = graph.edges[edge];
        graph.outgoing[value.source].push_back(static_cast<int>(edge));
        graph.incoming[value.destination].push_back(static_cast<int>(edge));
        for (int cell : value.painted) coveringEdges[cell].push_back(static_cast<int>(edge));
    }

    for (int cell = 0; cell < width * height; ++cell) {
        if (graph.open[cell] && !graph.initiallyPainted[cell])
            graph.requirements.push_back(coveringEdges[cell]);
    }
    // If every edge painting A also paints B, satisfying A satisfies B. Keep
    // only inclusion-minimal requirements. This changes no feasible route.
    std::sort(graph.requirements.begin(), graph.requirements.end(),
              [](const auto &left, const auto &right) {
                  return left.size() == right.size() ? left < right : left.size() < right.size();
              });
    std::vector<std::vector<int>> necessary;
    for (const auto &requirement : graph.requirements) {
        cancellation.poll();
        const bool redundant = std::any_of(necessary.begin(), necessary.end(),
            [&requirement](const auto &kept) {
                return std::includes(requirement.begin(), requirement.end(),
                                     kept.begin(), kept.end());
            });
        if (!redundant) necessary.push_back(requirement);
    }
    graph.requirements = std::move(necessary);
    return graph;
}

// Normalize harmless blocked swipes and stop at the actual completion. Never
// trust a supplied route length: only a replayed, fully covering route is an UB.
std::vector<int> verifiedHint(const Graph &graph, const uint8_t *directions,
                              int count, Cancellation &cancellation) {
    if (!directions || count <= 0) return {};
    auto painted = graph.initiallyPainted;
    int remaining = graph.remainingCount;
    int position = 0;
    std::vector<int> route;
    for (int index = 0; index < count && remaining > 0; ++index) {
        cancellation.poll();
        if (directions[index] > 3) return {};
        for (int edge : graph.outgoing[position]) {
            const auto &value = graph.edges[edge];
            if (value.direction != directions[index]) continue;
            route.push_back(edge);
            for (int cell : value.painted) {
                if (!painted[cell]) {
                    painted[cell] = 1;
                    --remaining;
                }
            }
            position = value.destination;
            break;
        }
    }
    return remaining == 0 ? route : std::vector<int>{};
}

// If avoiding A makes any other required cell B unreachable, every walk
// covering B also covers A. Drop A from the BFS mask. Remove one at a time
// so mutually implying cells retain a representative. Keep the full set of
// coverage rows in the integer model to strengthen its relaxation.
std::vector<size_t> independentRequirements(const Graph &graph, Cancellation &cancellation) {
    std::vector<size_t> required;
    for (size_t i = 0; i < graph.requirements.size(); ++i) required.push_back(i);
    std::vector<bool> blocked(graph.edges.size()), seen(graph.nodes.size());
    std::vector<int> queue;
    for (auto candidate = required.begin(); candidate != required.end();) {
        cancellation.poll();
        const auto &avoid = graph.requirements[*candidate];
        for (int edge : avoid) blocked[edge] = true;
        std::fill(seen.begin(), seen.end(), false);
        seen[0] = true;
        queue.clear();
        queue.push_back(0);
        for (size_t head = 0; head < queue.size(); ++head) {
            for (int edge : graph.outgoing[queue[head]]) {
                const int next = graph.edges[edge].destination;
                if (blocked[edge] || seen[next]) continue;
                seen[next] = true;
                queue.push_back(next);
            }
        }
        const bool implied = std::any_of(required.begin(), required.end(), [&](size_t other) {
            if (other == *candidate) return false;
            const auto &edges = graph.requirements[other];
            return std::none_of(edges.begin(), edges.end(), [&](int edge) {
                return !blocked[edge] && seen[graph.edges[edge].source];
            });
        });
        for (int edge : avoid) blocked[edge] = false;
        if (implied) candidate = required.erase(candidate);
        else ++candidate;
    }
    return required;
}

// The allocation cap selects an algorithm. It never limits the exact solver,
// which falls through to MIP for larger remaining problems.
bool solveSmallGraph(const Graph &graph, std::vector<int> &route,
                     bool &infeasible, Cancellation &cancellation) {
    constexpr uint32_t kMaximumStates = 1u << 20;
    const auto &required = graph.independent;
    const auto requirementCount = required.size();
    const uint32_t nodeCount = static_cast<uint32_t>(graph.nodes.size());
    if (requirementCount >= 20 || (uint64_t{1} << requirementCount) * nodeCount > kMaximumStates)
        return false;
    const uint32_t complete = (uint32_t{1} << requirementCount) - 1;
    std::vector<uint32_t> edgeMasks(graph.edges.size(), 0);
    for (size_t requirement = 0; requirement < requirementCount; ++requirement) {
        for (int edge : graph.requirements[required[requirement]])
            edgeMasks[edge] |= uint32_t{1} << requirement;
    }
    const auto stateCount = (complete + 1) * nodeCount;
    std::vector<int> parent(stateCount, -1);
    std::vector<int> parentEdge(stateCount, -1);
    std::vector<uint32_t> queue{0};
    parent[0] = 0;
    for (size_t head = 0; head < queue.size(); ++head) {
        if ((head & 255) == 0) cancellation.poll();
        const uint32_t state = queue[head];
        const uint32_t mask = state / nodeCount;
        const uint32_t node = state % nodeCount;
        for (int edge : graph.outgoing[node]) {
            const uint32_t nextMask = mask | edgeMasks[edge];
            const uint32_t next = nextMask * nodeCount + graph.edges[edge].destination;
            if (parent[next] != -1) continue;
            parent[next] = static_cast<int>(state);
            parentEdge[next] = edge;
            if (nextMask == complete) {
                for (uint32_t cursor = next; cursor != 0; cursor = parent[cursor])
                    route.push_back(parentEdge[cursor]);
                std::reverse(route.begin(), route.end());
                cancellation.poll();
                return true;
            }
            queue.push_back(next);
        }
    }
    infeasible = true;
    return true;
}

// Repeatedly take a shortest path that paints a new cell. This cheaply supplies
// a feasible incumbent and substantially tightens the route-length bound.
// Directed mazes can trap this heuristic, so a failed attempt supplies no bound.
std::vector<int> greedyRoute(const Graph &graph, int directionOffset,
                             Cancellation &cancellation) {
    auto painted = graph.initiallyPainted;
    int remaining = graph.remainingCount;
    int position = 0;
    std::vector<int> route;
    while (remaining > 0) {
        cancellation.poll();
        std::vector<int> parentEdge(graph.nodes.size(), -1);
        std::vector<int> queue{position};
        parentEdge[position] = -2;
        int paintingEdge = -1;
        for (size_t head = 0; head < queue.size() && paintingEdge < 0; ++head) {
            const int node = queue[head];
            // Rotating tie breaks cheaply diversifies the incumbent candidates.
            for (int offset = 0; offset < 4 && paintingEdge < 0; ++offset) {
                const int direction = (offset + directionOffset) % 4;
                for (int edge : graph.outgoing[node]) {
                    const auto &value = graph.edges[edge];
                    if (value.direction != direction) continue;
                    if (std::any_of(value.painted.begin(), value.painted.end(),
                                    [&painted](int cell) { return !painted[cell]; })) {
                        paintingEdge = edge;
                        break;
                    }
                    if (parentEdge[value.destination] == -1) {
                        parentEdge[value.destination] = edge;
                        queue.push_back(value.destination);
                    }
                }
            }
        }
        if (paintingEdge < 0) return {};
        std::vector<int> segment{paintingEdge};
        for (int node = graph.edges[paintingEdge].source; node != position;) {
            const int edge = parentEdge[node];
            segment.push_back(edge);
            node = graph.edges[edge].source;
        }
        for (auto iterator = segment.rbegin(); iterator != segment.rend(); ++iterator) {
            const auto &value = graph.edges[*iterator];
            route.push_back(*iterator);
            position = value.destination;
            for (int cell : value.painted) {
                if (!painted[cell]) {
                    painted[cell] = 1;
                    --remaining;
                }
            }
        }
    }
    return route;
}

struct MatrixBuilder {
    HighsLp lp;

    explicit MatrixBuilder(int columns) {
        lp.num_col_ = columns;
        lp.num_row_ = 0;
        lp.sense_ = ObjSense::kMinimize;
        lp.a_matrix_.format_ = MatrixFormat::kRowwise;
        lp.a_matrix_.start_.assign(1, 0);
    }

    void row(const std::vector<std::pair<int, double>> &terms, double lower, double upper) {
        // Consolidate contributions before passing a sparse matrix to HiGHS.
        auto sorted = terms;
        std::sort(sorted.begin(), sorted.end(), [](const auto &left, const auto &right) {
            return left.first < right.first;
        });
        for (size_t index = 0; index < sorted.size();) {
            const int column = sorted[index].first;
            double value = 0;
            do { value += sorted[index++].second; }
            while (index < sorted.size() && sorted[index].first == column);
            if (value == 0) continue;
            lp.a_matrix_.index_.push_back(column);
            lp.a_matrix_.value_.push_back(value);
        }
        lp.a_matrix_.start_.push_back(static_cast<HighsInt>(lp.a_matrix_.index_.size()));
        lp.row_lower_.push_back(lower);
        lp.row_upper_.push_back(upper);
        ++lp.num_row_;
    }
};

HighsLp makeModel(const Graph &graph, int upperBound, Cancellation &cancellation) {
    const int edges = static_cast<int>(graph.edges.size());
    MatrixBuilder model(edges);
    model.lp.col_cost_.assign(edges, 1);
    model.lp.col_lower_.assign(edges, 0);
    model.lp.col_upper_.assign(edges, upperBound);

    for (const auto &requirement : graph.requirements) {
        cancellation.poll();
        std::vector<std::pair<int, double>> terms;
        for (int edge : requirement) terms.emplace_back(edge, 1);
        model.row(terms, 1, kHighsInf);
    }
    for (size_t node = 0; node < graph.nodes.size(); ++node) {
        std::vector<std::pair<int, double>> terms;
        for (int edge : graph.outgoing[node]) terms.emplace_back(edge, 1);
        for (int edge : graph.incoming[node]) terms.emplace_back(edge, -1);
        // An Euler walk starts at node zero and may finish at any node.
        model.row(terms, node == 0 ? 0 : -1, node == 0 ? 1 : 0);
    }
    std::vector<std::pair<int, double>> total;
    for (int edge = 0; edge < edges; ++edge) total.emplace_back(edge, 1);
    model.row(total, 0, upperBound);

    model.lp.setMatrixDimensions();
    return std::move(model.lp);
}

// For one coverage requirement, redirect every edge that paints it to a
// virtual sink. A covering walk must reach the sink on its first such swipe.
// Thus every start-to-sink cut must have at least one traversal. Separate
// violated cuts with unit-demand max flow, even for fractional LP solutions.
struct CoverageNetwork {
    struct Arc {
        int destination;
        double capacity;
    };
    const int sink;
    std::vector<std::vector<int>> incident;
    std::vector<Arc> arcs;
    std::vector<int> parent;
    std::vector<int> queue;

    explicit CoverageNetwork(const Graph &graph)
        : sink(static_cast<int>(graph.nodes.size())), incident(sink + 1),
          arcs(2 * graph.edges.size()), parent(sink + 1) {
        queue.reserve(sink + 1);
    }

    void reset(const Graph &graph, const std::vector<double> &values,
               const std::vector<int> &requirement) {
        for (auto &list : incident) list.clear();
        // Each forward arc is paired with its residual reverse at index i ^ 1.
        for (size_t edge = 0; edge < graph.edges.size(); ++edge) {
            arcs[2 * edge] = {graph.edges[edge].destination, values[edge]};
            arcs[2 * edge + 1] = {graph.edges[edge].source, 0};
        }
        for (int edge : requirement) arcs[2 * edge].destination = sink;
        for (int i = 0; i < static_cast<int>(arcs.size()); i += 2) {
            if (arcs[i].capacity <= 0) continue;
            incident[arcs[i + 1].destination].push_back(i);
            incident[arcs[i].destination].push_back(i + 1);
        }
    }

    // On failure, parent marks the whole reachable side of the cut.
    bool search(bool backwards) {
        const int start = backwards ? sink : 0;
        const int goal = backwards ? 0 : sink;
        std::fill(parent.begin(), parent.end(), -1);
        parent[start] = 0;
        queue.clear();
        queue.push_back(start);
        for (size_t head = 0; head < queue.size(); ++head) {
            for (int arc : incident[queue[head]]) {
                const int next = arcs[arc].destination;
                const int residual = backwards ? (arc ^ 1) : arc;
                if (parent[next] != -1 || arcs[residual].capacity <= 1e-9)
                    continue;
                parent[next] = arc;
                if (next == goal) return true;
                queue.push_back(next);
            }
        }
        return false;
    }

    bool canDeliverUnit(Cancellation &cancellation) {
        double remaining = 1;
        while (remaining > kProofTolerance) {
            if (!search(false)) return false;
            cancellation.poll();
            double amount = remaining;
            for (int node = sink; node != 0; node = arcs[parent[node] ^ 1].destination)
                amount = std::min(amount, arcs[parent[node]].capacity);
            for (int node = sink; node != 0; node = arcs[parent[node] ^ 1].destination) {
                arcs[parent[node]].capacity -= amount;
                arcs[parent[node] ^ 1].capacity += amount;
            }
            remaining -= amount;
        }
        return true;
    }

    // Include zero-valued edges too. A different feasible walk can cross
    // this boundary anywhere, including by painting the cell directly.
    void collectCut(bool backwards, const std::vector<double> &values,
                    std::set<std::vector<int>> &cuts) const {
        std::vector<int> cut;
        double capacity = 0;
        for (int edge = 0; edge < static_cast<int>(values.size()); ++edge) {
            const bool sourceSeen = parent[arcs[2 * edge + 1].destination] != -1;
            const bool destinationSeen = parent[arcs[2 * edge].destination] != -1;
            if (sourceSeen != backwards && destinationSeen == backwards) {
                cut.push_back(edge);
                capacity += values[edge];
            }
        }
        if (capacity < 1 - kProofTolerance) cuts.insert(std::move(cut));
    }
};

std::set<std::vector<int>> connectivityCuts(const Graph &graph,
                                            const std::vector<double> &values,
                                            Cancellation &cancellation) {
    CoverageNetwork network(graph);
    std::set<std::vector<int>> cuts;
    // A path of unit-capacity edges already delivers the required flow.
    // Find all such paths once before building any residual networks.
    std::vector<bool> reachable(graph.nodes.size());
    std::vector<int> pending{0};
    reachable[0] = true;
    for (size_t i = 0; i < pending.size(); ++i) {
        for (int edge : graph.outgoing[pending[i]]) {
            const int destination = graph.edges[edge].destination;
            if (values[edge] >= 1 - kProofTolerance && !reachable[destination]) {
                reachable[destination] = true;
                pending.push_back(destination);
            }
        }
    }
    // Any unit flow to B also delivers a unit to every prerequisite A:
    // truncate each path in its decomposition at its first swipe painting A.
    for (size_t index : graph.independent) {
        cancellation.poll();
        const auto &requirement = graph.requirements[index];
        if (std::any_of(requirement.begin(), requirement.end(), [&](int edge) {
            return values[edge] >= 1 - kProofTolerance && reachable[graph.edges[edge].source];
        })) continue;
        network.reset(graph, values, requirement);
        if (network.canDeliverUnit(cancellation)) continue;
        // Both the vertices reachable from the start and the complement of
        // those that can reach the sink give valid (often distinct) cuts.
        network.collectCut(false, values, cuts);
        if (!network.search(true)) network.collectCut(true, values, cuts);
    }
    return cuts;
}

bool reconstruct(const Graph &graph, const std::vector<double> &solution, int upperBound,
                 std::vector<uint8_t> &directions, Cancellation &cancellation) {
    if (solution.size() < graph.edges.size()) return false;
    std::vector<int> counts;
    int total = 0;
    for (size_t edge = 0; edge < graph.edges.size(); ++edge) {
        const double value = solution[edge];
        if (!std::isfinite(value) || value < -kProofTolerance || value > upperBound + kProofTolerance)
            return false;
        const int rounded = static_cast<int>(std::round(value));
        if (std::abs(value - rounded) > kProofTolerance) return false;
        total += rounded;
        if (total > upperBound) return false;
        counts.push_back(rounded);
    }

    // Hierholzer reconstruction retains multiplicities without expanding all
    // adjacency lists. Replay below also rejects any disconnected solution.
    std::vector<size_t> next(graph.nodes.size(), 0);
    std::vector<std::pair<int, int>> stack{{0, -1}};
    std::vector<int> reverseRoute;
    while (!stack.empty()) {
        cancellation.poll();
        const int node = stack.back().first;
        const auto &outgoing = graph.outgoing[node];
        while (next[node] < outgoing.size() && counts[outgoing[next[node]]] == 0) ++next[node];
        if (next[node] == outgoing.size()) {
            if (stack.back().second >= 0) reverseRoute.push_back(stack.back().second);
            stack.pop_back();
        } else {
            const int edge = outgoing[next[node]];
            --counts[edge];
            stack.emplace_back(graph.edges[edge].destination, edge);
        }
    }
    if (static_cast<int>(reverseRoute.size()) != total) return false;

    int position = 0;
    auto painted = graph.initiallyPainted;
    for (auto iterator = reverseRoute.rbegin(); iterator != reverseRoute.rend(); ++iterator) {
        cancellation.poll();
        const auto &edge = graph.edges[*iterator];
        if (edge.source != position) return false;
        position = edge.destination;
        for (int cell : edge.painted) painted[cell] = 1;
        directions.push_back(edge.direction);
    }
    return painted == graph.open;
}

// Given any row multipliers y, write the objective as
//     y * (A x) + (cost - y A) * x.
// Minimize each term over the row and column bounds respectively. This is a
// lower bound even if y is inaccurate. All finite bounds and coefficients in
// this model are integers. Use fixed-point multipliers and a wide accumulator
// so a floating-point rounding error can never prune a shorter route.
int certifiedBound(const HighsLp &lp, const std::vector<double> &multipliers,
                   int cost, int cap) {
    if (lp.a_matrix_.format_ != MatrixFormat::kColwise ||
        multipliers.size() != static_cast<size_t>(lp.num_row_)) return 0;
    constexpr int64_t scale = int64_t{1} << 30;
    // Prices below 2^50 in fixed point, 32-bit sparse indices, unit matrix
    // entries and 16-bit bounds leave ample headroom in 128 bits.
    std::vector<int64_t> prices(lp.num_row_);
    __int128 bound = 0;
    for (int row = 0; row < lp.num_row_; ++row) {
        const double y = multipliers[row];
        if (!std::isfinite(y) || std::abs(y) >= (1 << 20)) return 0;
        int64_t price = std::llround(y * scale);
        if (price < 0 && lp.row_upper_[row] == kHighsInf) price = 0;
        prices[row] = price;
        const double limit = price < 0 ? lp.row_upper_[row] : lp.row_lower_[row];
        bound += static_cast<__int128>(price) * static_cast<int>(limit);
    }
    const auto &a = lp.a_matrix_;
    for (int col = 0; col < lp.num_col_; ++col) {
        __int128 residual = cost * scale;
        for (int k = a.start_[col]; k < a.start_[col + 1]; ++k)
            residual -= static_cast<int>(a.value_[k]) * prices[a.index_[k]];
        const double limit = residual < 0 ? lp.col_upper_[col] : lp.col_lower_[col];
        bound += residual * static_cast<int>(limit);
    }
    if (bound <= 0) return 0;
    return static_cast<int>(std::min<__int128>(cap, (bound + scale - 1) / scale));
}

bool addCuts(Highs &highs, const std::set<std::vector<int>> &cuts) {
    std::vector<HighsInt> starts, indices;
    for (const auto &cut : cuts) {
        starts.push_back(static_cast<HighsInt>(indices.size()));
        indices.insert(indices.end(), cut.begin(), cut.end());
    }
    const std::vector<double> lower(cuts.size(), 1), upper(cuts.size(), kHighsInf);
    const std::vector<double> coefficients(indices.size(), 1);
    return highs.addRows(static_cast<HighsInt>(cuts.size()), lower.data(), upper.data(),
                         static_cast<HighsInt>(indices.size()), starts.data(), indices.data(),
                         coefficients.data()) == HighsStatus::kOk;
}

// Most mazes need only a few integer decisions after connectivity cuts.
// Reuse the same LP basis and all globally valid cuts across those decisions.
// A false return hands the entire board to the uncapped integer optimizer.
struct RouteSearch {
    const Graph &graph;
    Highs &highs;
    Cancellation &cancellation;
    const int upperBound;
    std::vector<uint8_t> best;
    int remainingRelaxations = 512;

    int incumbent() const {
        return best.empty() ? upperBound + 1 : static_cast<int>(best.size());
    }

    bool explore(int depth) {
        if (depth >= 64) return false;
        while (remainingRelaxations > 0) {
            --remainingRelaxations;
            cancellation.poll();
            const auto status = highs.run();
            cancellation.poll();
            if (status == HighsStatus::kError) return false;
            const auto &lp = highs.getLp();
            if (highs.getModelStatus() == HighsModelStatus::kInfeasible) {
                // A positive lower bound on the identically zero objective
                // certifies that no feasible point exists in this branch.
                std::vector<double> ray(lp.num_row_);
                bool found = false;
                return highs.getDualRay(found, ray.data()) == HighsStatus::kOk && found &&
                       certifiedBound(lp, ray, 0, 1) > 0;
            }
            const auto &solution = highs.getSolution();
            if (highs.getModelStatus() != HighsModelStatus::kOptimal ||
                !solution.value_valid || !solution.dual_valid ||
                solution.col_value.size() != graph.edges.size()) return false;
            const int bound = certifiedBound(lp, solution.row_dual, 1, upperBound + 1);
            if (bound >= incumbent()) return true;

            // Split on the edge whose traversal count is furthest from integral.
            int split = -1;
            double largest = kProofTolerance;
            const auto &values = solution.col_value;
            for (int edge = 0; edge < lp.num_col_; ++edge) {
                const double value = values[edge];
                if (!std::isfinite(value) || value < -kProofTolerance ||
                    value > upperBound + kProofTolerance) return false;
                const double fraction = std::abs(value - std::round(value));
                if (fraction > largest) {
                    largest = fraction;
                    split = edge;
                }
            }
            if (split < 0) {
                std::vector<uint8_t> candidate;
                if (reconstruct(graph, values, upperBound, candidate, cancellation)) {
                    if (static_cast<int>(candidate.size()) != bound) return false;
                    best = std::move(candidate);
                    return true;
                }
            }
            const auto cuts = connectivityCuts(graph, values, cancellation);
            if (!cuts.empty()) {
                if (!addCuts(highs, cuts)) return false;
                continue;
            }
            if (split < 0) return false;

            // The two intervals partition every possible integer count. A
            // route meeting the parent bound makes its sibling unnecessary.
            const double low = lp.col_lower_[split], high = lp.col_upper_[split];
            const double pivot = std::floor(values[split]);
            if (pivot < low || pivot >= high) return false;
            const auto child = [&](double from, double to) {
                return highs.changeColBounds(split, from, to) == HighsStatus::kOk &&
                       explore(depth + 1);
            };
            const bool proved = child(low, pivot) &&
                                (incumbent() <= bound || child(pivot + 1, high));
            return highs.changeColBounds(split, low, high) == HighsStatus::kOk && proved;
        }
        return false;
    }
};

PrismOptimizerResult solve(int width, int height, const uint8_t *open, int start,
                           const uint8_t *initiallyPainted,
                           const uint8_t *hint, int hintCount, Cancellation &cancellation,
                           uint8_t *output, int capacity) {
    if (width < 1 || height < 1 || width > 16 || height > 16 || !open ||
        start < 0 || start >= width * height || hintCount < 0 ||
        (hintCount > 0 && !hint) || capacity < 0 || (capacity > 0 && !output))
        return failure(PrismOptimizerStatusInvalidInput);
    for (int cell = 0; cell < width * height; ++cell) {
        if (open[cell] > 1 || (initiallyPainted && initiallyPainted[cell] > open[cell]))
            return failure(PrismOptimizerStatusInvalidInput);
    }
    if (!open[start] || (initiallyPainted && !initiallyPainted[start]))
        return failure(PrismOptimizerStatusInvalidInput);
    cancellation.poll();
    Graph graph = makeGraph(width, height, open, start, initiallyPainted, cancellation);
    if (graph.remainingCount == 0) return {PrismOptimizerStatusOptimal, 0, 0, 0};
    if (graph.requirements.empty() || graph.requirements.front().empty())
        return failure(PrismOptimizerStatusInfeasible);

    graph.independent = independentRequirements(graph, cancellation);
    std::vector<int> smallRoute;
    bool smallInfeasible = false;
    if (solveSmallGraph(graph, smallRoute, smallInfeasible, cancellation)) {
        if (smallInfeasible) return failure(PrismOptimizerStatusInfeasible);
        std::vector<uint8_t> directions;
        for (int edge : smallRoute) directions.push_back(graph.edges[edge].direction);
        if (verifiedHint(graph, directions.data(), static_cast<int>(directions.size()),
                         cancellation) != smallRoute)
            return failure(PrismOptimizerStatusUnproven);
        const int minimum = static_cast<int>(directions.size());
        cancellation.poll();
        if (capacity < minimum)
            return {PrismOptimizerStatusInsufficientCapacity, -1, minimum, static_cast<double>(minimum)};
        std::copy(directions.begin(), directions.end(), output);
        return {PrismOptimizerStatusOptimal, minimum, minimum, static_cast<double>(minimum)};
    }

    auto route = verifiedHint(graph, hint, hintCount, cancellation);
    for (int offset = 0; offset < 4; ++offset) {
        auto candidate = greedyRoute(graph, offset, cancellation);
        if (!candidate.empty() && (route.empty() || candidate.size() < route.size()))
            route = std::move(candidate);
    }
    // Without a valid hint, a shortest covering walk has at most R first-paint
    // events. Between consecutive events, delete repeated-position loops (they
    // paint nothing new): each segment then has at most N edges. N*R is a
    // finite, valid bound on some optimum, even on non-strongly-connected graphs.
    const int universalBound = static_cast<int>(graph.nodes.size()) * graph.remainingCount;
    int upperBound = route.empty() ? universalBound
        : std::min(universalBound, static_cast<int>(route.size()));

    Highs highs;
    const auto option = [&highs](const char *name, auto value) {
        return highs.setOptionValue(name, value) == HighsStatus::kOk;
    };
    if (!option("output_flag", false) || !option("log_to_console", false) ||
        !option("threads", 1) || !option("parallel", "off") ||
        !option("time_limit", kHighsInf) || !option("mip_max_nodes", kHighsIInf) ||
        !option("mip_rel_gap", 0.0) || !option("mip_abs_gap", 0.0) ||
        !option("mip_feasibility_tolerance", 1e-8) ||
        !option("primal_feasibility_tolerance", 1e-8) ||
        !option("dual_feasibility_tolerance", 1e-8))
        return failure(PrismOptimizerStatusInternalError);

    const HighsCallbackFunctionType callback = [](int, const std::string &,
        const HighsCallbackOutput *, HighsCallbackInput *input, void *context) {
        auto &token = *static_cast<Cancellation *>(context);
        if (input && token.check()) input->user_interrupt = true;
    };
    if (highs.setCallback(callback, &cancellation) != HighsStatus::kOk)
        return failure(PrismOptimizerStatusInternalError);
    for (const int callbackType : {kCallbackSimplexInterrupt, kCallbackIpmInterrupt, kCallbackMipInterrupt}) {
        if (highs.startCallback(callbackType) != HighsStatus::kOk)
            return failure(PrismOptimizerStatusInternalError);
    }

    cancellation.poll();
    if (highs.passModel(makeModel(graph, upperBound, cancellation)) != HighsStatus::kOk)
        return failure(PrismOptimizerStatusInternalError);
    RouteSearch search{graph, highs, cancellation, upperBound, {}};
    if (!route.empty() && static_cast<int>(route.size()) <= upperBound) {
        for (int edge : route) search.best.push_back(graph.edges[edge].direction);
    }
    const bool proved = search.explore(0);
    cancellation.poll();
    if (proved) {
        if (search.best.empty()) return failure(PrismOptimizerStatusInfeasible);
        const int moves = search.incumbent();
        const auto replay = verifiedHint(graph, search.best.data(), moves, cancellation);
        if (static_cast<int>(replay.size()) != moves)
            return failure(PrismOptimizerStatusUnproven);
        cancellation.poll();
        if (capacity < moves)
            return {PrismOptimizerStatusInsufficientCapacity, -1, moves, static_cast<double>(moves)};
        std::copy(search.best.begin(), search.best.end(), output);
        return {PrismOptimizerStatusOptimal, moves, moves, static_cast<double>(moves)};
    }

    // Discard all branch restrictions. A shorter replayed route can still
    // tighten the global bound and warm-start the unrestricted MIP.
    if (search.incumbent() < upperBound) {
        auto improved = verifiedHint(graph, search.best.data(), search.incumbent(), cancellation);
        if (!improved.empty()) {
            upperBound = static_cast<int>(improved.size());
            route = std::move(improved);
        }
    }
    if (highs.passModel(makeModel(graph, upperBound, cancellation)) != HighsStatus::kOk)
        return failure(PrismOptimizerStatusInternalError);
    HighsSolution warmStart;
    if (!route.empty() && static_cast<int>(route.size()) <= upperBound) {
        warmStart.col_value.assign(graph.edges.size(), 0);
        for (int edge : route) ++warmStart.col_value[edge];
        warmStart.value_valid = true;
    }

    // Strengthen the continuous relaxation first, reusing its simplex basis.
    // Integer optima can expose new disconnected cycles, so separate again
    // after each MIP solve. Every added row is valid for every covering walk.
    bool enforcingIntegrality = false;
    for (;;) {
        if (enforcingIntegrality && warmStart.value_valid &&
            highs.setSolution(warmStart) == HighsStatus::kError)
            return failure(PrismOptimizerStatusInternalError);
        cancellation.poll();
        const auto runStatus = highs.run();
        cancellation.poll();
        if (runStatus == HighsStatus::kError) return failure(PrismOptimizerStatusInternalError);
        if (highs.getModelStatus() == HighsModelStatus::kInfeasible)
            return failure(PrismOptimizerStatusInfeasible);
        const auto &solution = highs.getSolution();
        if (highs.getModelStatus() != HighsModelStatus::kOptimal || !solution.value_valid ||
            solution.col_value.size() != graph.edges.size() ||
            !std::all_of(solution.col_value.begin(), solution.col_value.end(),
                         [](double value) { return std::isfinite(value); }))
            return failure(PrismOptimizerStatusUnproven);

        const auto cuts = connectivityCuts(graph, solution.col_value, cancellation);
        if (cuts.empty()) {
            // With integral counts, every requirement now has a reachable
            // painting edge. Any disconnected cycles could be deleted while
            // retaining a covering walk, contradicting optimality.
            if (enforcingIntegrality) break;
            const std::vector<HighsVarType> types(graph.edges.size(), HighsVarType::kInteger);
            if (highs.changeColsIntegrality(0, static_cast<int>(types.size()) - 1, types.data())
                != HighsStatus::kOk)
                return failure(PrismOptimizerStatusInternalError);
            enforcingIntegrality = true;
            continue;
        }
        if (!addCuts(highs, cuts)) return failure(PrismOptimizerStatusInternalError);
    }

    std::vector<uint8_t> directions;
    if (!highs.getSolution().value_valid ||
        !reconstruct(graph, highs.getSolution().col_value, upperBound, directions, cancellation))
        return failure(PrismOptimizerStatusUnproven);
    const int minimum = static_cast<int>(directions.size());
    const auto &info = highs.getInfo();
    const double bound = info.mip_dual_bound;
    if (!std::isfinite(info.objective_function_value) || !std::isfinite(bound) ||
        std::abs(info.objective_function_value - minimum) > kProofTolerance ||
        bound > minimum + kProofTolerance ||
        std::ceil(bound - kProofTolerance) != minimum)
        return failure(PrismOptimizerStatusUnproven);
    cancellation.poll();
    if (capacity < minimum) return {PrismOptimizerStatusInsufficientCapacity, -1, minimum, bound};
    if (!directions.empty()) std::copy(directions.begin(), directions.end(), output);
    return {PrismOptimizerStatusOptimal, minimum, minimum, bound};
}

} // namespace

extern "C" PrismOptimizerResult PrismOptimizerSolve(
    int32_t width, int32_t height, const uint8_t *open_cells, int32_t start_index,
    const uint8_t *hint_directions, int32_t hint_count,
    PrismOptimizerCancelCallback cancel, void *context,
    uint8_t *route_out, int32_t route_capacity
) {
    try {
        Cancellation cancellation{cancel, context};
        return solve(width, height, open_cells, start_index, nullptr, hint_directions, hint_count,
                     cancellation, route_out, route_capacity);
    } catch (const Cancelled &) {
        return failure(PrismOptimizerStatusCancelled);
    } catch (...) {
        // Includes allocation failures. No C++ exception may cross into Swift.
        return failure(PrismOptimizerStatusInternalError);
    }
}

extern "C" PrismOptimizerResult PrismOptimizerSolveState(
    int32_t width, int32_t height, const uint8_t *open_cells, int32_t position_index,
    const uint8_t *painted_cells, const uint8_t *hint_directions, int32_t hint_count,
    PrismOptimizerCancelCallback cancel, void *context,
    uint8_t *route_out, int32_t route_capacity
) {
    if (!painted_cells) return failure(PrismOptimizerStatusInvalidInput);
    try {
        Cancellation cancellation{cancel, context};
        return solve(width, height, open_cells, position_index, painted_cells,
                     hint_directions, hint_count, cancellation, route_out, route_capacity);
    } catch (const Cancelled &) {
        return failure(PrismOptimizerStatusCancelled);
    } catch (...) {
        return failure(PrismOptimizerStatusInternalError);
    }
}
