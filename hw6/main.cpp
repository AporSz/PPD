#include <fstream>
#include <iostream>
#include <chrono>
#include <charconv>
#include <queue>
#include <vector>
#include <mutex>
#include <condition_variable>
#include <tuple>
#include <thread>
#include <filesystem>
#include <string>
#include <stdexcept>

#include "SolutionQueue.h"

#define STOP_FLAG (-100)

using namespace std;

const filesystem::path project_directory = filesystem::path(__FILE__).parent_path();

mutex queue_mutex;
condition_variable queue_not_empty;
condition_variable queue_not_full;

SolutionQueue l;
queue<tuple<int,int>> q;

void enqueue(int id, int grade, size_t max_queue_size) {
    unique_lock<mutex> lock(queue_mutex);
    queue_not_full.wait(lock, [max_queue_size] {
        return q.size() < max_queue_size;
    });
    q.emplace(id, grade);
    lock.unlock();
    queue_not_empty.notify_one();
}

void sequential() {
    SolutionQueue q;
    for (int i = 1; i <= 10; i++) {
        ifstream input(project_directory / "files" / ("project" + to_string(i) + ".txt"));
        int id, x;
        while (input >> id >> x) {
            q.add(id, x);
        }
    }

    ofstream output(project_directory / "S_Results.txt");
    while (!q.isEmpty()) {
        const auto result = q.pop();
        output << result.first << " " << result.second / 10.0 << endl;
    }
}

void producer(int start, int end, size_t max_queue_size) {
    for (int i = start; i < end; i++) {
        ifstream input(project_directory / "files" / ("project" + to_string(i + 1) + ".txt"));
        int id, x;
        while (input >> id >> x) {
            enqueue(id, x, max_queue_size);
        }
    }
}

void consumer() {
    while (true) {
        tuple<int, int> result;
        {
            unique_lock<mutex> lock(queue_mutex);
            queue_not_empty.wait(lock, [] {
                return !q.empty();
            });
            result = q.front();
            q.pop();
        }
        queue_not_full.notify_one();

        const int id = get<0>(result);
        const int x = get<1>(result);
        if (id == STOP_FLAG) {
            return;
        }

        l.add(id, x);
    }
}

void multi_threaded(int p, int pr, size_t max_queue_size) {
    vector<thread> producers;
    vector<thread> consumers;

    int size = 10 / pr;
    int extra = 10 % pr;
    int start = 0;

    for (int i = 0; i < pr - 1; i++) {
        int end = start + size;
        if (i < extra) {
            end++;
        }
        producers.emplace_back(producer, start, end, max_queue_size);
        start = end;
    }

    for (int i = 0; i < p - pr; i++) {
        consumers.emplace_back(consumer);
    }

    int end = start + size;
    producer(start, end, max_queue_size);

    for (auto &t : producers) {
        t.join();
    }

    for (int i = 0; i < p - pr; i++) {
        enqueue(STOP_FLAG, 0, max_queue_size);
    }

    for (auto &t : consumers) {
        t.join();
    }

    ofstream output(project_directory / "Results.txt");
    while (!l.isEmpty()) {
        const auto result = l.pop();
        output << result.first << " " << result.second / 10.0 << endl;
    }
}

int parse_positive_integer(const string& argument) {
    int value;
    const char* begin = argument.data();
    const char* end = begin + argument.size();
    const auto result = from_chars(begin, end, value);
    if (result.ec != errc() || result.ptr != end || value <= 0) {
        throw invalid_argument("arguments must be positive integers.");
    }
    return value;
}

int main(int argc, char* argv[]) {
    if (argc != 5) {
        cerr << "Usage: hw6 <p> <pr> <s|m> <max-queue-size>\n";
        return 1;
    }

    int p;
    int pr;
    size_t max_queue_size;
    try {
        p = parse_positive_integer(argv[1]);
        pr = parse_positive_integer(argv[2]);
        max_queue_size = static_cast<size_t>(parse_positive_integer(argv[4]));
    } catch (const invalid_argument& error) {
        cerr << "Error: " << error.what() << '\n';
        return 1;
    }

    const string type = argv[3];
    if (type != "s" && type != "m") {
        cerr << "Error: type must be 's' (sequential) or 'm' (multi-threaded).\n";
        return 1;
    }

    if (type == "m" &&
        ((p != 4 && p != 8 && p != 16) || (pr != 2 && pr != 3) || pr >= p)) {
        cerr << "Error: mode 'm' requires p=4, 8, or 16 and pr=2 or 3.\n";
        return 1;
    }

    const auto start = chrono::steady_clock::now();
    if (type == "s") {
        sequential();
    } else {
        multi_threaded(p, pr, max_queue_size);
    }
    const auto finish = chrono::steady_clock::now();

    const chrono::duration<double> elapsed = finish - start;
    cout << "Execution time: " << elapsed.count() << " seconds\n";
    return 0;
}
