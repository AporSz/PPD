//
// Created by apor on 11/15/26.
//

#include "SolutionQueue.h"

#include <stdexcept>

SolutionQueue::SolutionQueue() {
    this->head = nullptr;
    this->tail = nullptr;
}

bool SolutionQueue::isEmpty() const {
    return this->head == nullptr;
}

void SolutionQueue::add(int ID, int grade) {
    if (this->isEmpty()) {
        this->head = new Node(ID, grade, nullptr);
        this->tail = this->head;
    }
    else {
        if (ID < this->head->ID) {
            Node* temp = new Node(ID, grade, this->head);
            this->head = temp;
        }
        else {
            Node* aux = this->head;
            Node* prev = nullptr;
            while (aux != nullptr && aux->ID < ID) {
                prev = aux;
                aux = aux->next;
            }
            if (aux != nullptr) {
                if (aux->ID > ID) {
                    Node* temp = new Node(ID, grade, aux);
                    prev->next = temp;
                }
                else {
                    aux->grade += grade;
                }
            }
            else {
                Node* temp = new Node(ID, grade, nullptr);
                this->tail = temp;
                prev->next = temp;
            }
        }
    }
}

Node SolutionQueue::pop() {
    if (this->isEmpty()) {
        throw std::out_of_range("Cannot pop from an empty queue");
    }
    else {
        if (this->head->next == nullptr) {
            Node n { .ID = this->head->ID, .grade = this->head->grade, .next = nullptr };
            this->tail = nullptr;
            delete this->head;
            this->head = nullptr;

            return n;
        }
        else {
            Node n { .ID = this->head->ID, .grade = this->head->grade, .next = nullptr };
            Node* aux = this->head;
            this->head = this->head->next;
            aux->next = nullptr;
            delete aux;
            return n;
        }
    }
}

SolutionQueue::~SolutionQueue() {
    delete this->head;
}
