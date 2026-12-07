//
// Created by apor on 11/15/26.
//

#include "SolutionQueue.h"

#include <stdexcept>

SolutionQueue::SolutionQueue() {
    this->tail = new Node(SENTINEL_ID, SENTINEL_GRADE, nullptr);
    this->head = new Node(SENTINEL_ID, SENTINEL_GRADE, this->tail);
}

bool SolutionQueue::isEmpty() {
    lock_guard lock_h(this->head->m);
    lock_guard lock_t(this->tail->m);
    return this->head->next == this->tail;

}

void SolutionQueue::add(const int ID, const int grade) {
    unique_lock<mutex> lock(this->id_mutex[ID-1]);
    unique_lock<mutex> l(ai_mutex);
    if (ai_list.contains(ID)) {
        return;
    }
    l.unlock();

    if (grade == -1) {
        unique_lock<mutex> lock(this->ai_mutex);
        ai_list.insert(ID);
        lock.unlock();

        this->head->m.lock();
        this->head->next->m.lock();
        Node* aux = this->head->next;
        Node* prev = this->head;

        while (aux != tail && aux->ID < ID) {
            prev->m.unlock();
            prev = aux;
            aux->next->m.lock();
            aux = aux->next;
        }

        if (aux->ID == ID) {
            aux->next->m.lock();
            prev->next = aux->next;
            aux->next = nullptr;
            aux->m.unlock();
            delete aux;

            prev->next->m.unlock();
            prev->m.unlock();

            return;
        }

        prev->m.unlock();
        aux->m.unlock();

        return;
    }

    this->head->m.lock();
    this->head->next->m.lock();
    Node* aux = this->head->next;
    Node* prev = this->head;

    while (aux != tail && aux->ID < ID) {
        prev->m.unlock();
        prev = aux;
        aux->next->m.lock();
        aux = aux->next;
    }
    if (aux != tail) {
        if (aux->ID > ID) {
            Node* temp = new Node(ID, grade, aux);
            prev->next = temp;
        }
        else {
            aux->grade += grade;
        }
    }
    else {
        Node* temp = new Node(ID, grade, tail);
        prev->next = temp;
    }
    prev->m.unlock();
    aux->m.unlock();
}

pair<int, int> SolutionQueue::pop() {
    lock_guard<mutex> lock_head(head->m);

    Node* first = head->next;
    if (first == tail) {
        throw out_of_range("Cannot pop from an empty list");
    }

    unique_lock<mutex> lock_first(first->m);

    pair<int, int> result{first->ID, first->grade};
    head->next = first->next;
    first->next = nullptr;

    lock_first.unlock();
    delete first;

    return result;
}

SolutionQueue::~SolutionQueue() {
    delete this->head;
}

set<int> SolutionQueue::getAiList() {
    return this->ai_list;
}
